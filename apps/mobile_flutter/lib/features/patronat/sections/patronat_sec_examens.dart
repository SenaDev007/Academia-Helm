// ═══════════════════════════════════════════════════════════════════════════
// SECTIONS EXAMENS & RESSOURCES — ACADÉMIA FEDERIS (application patronat)
// Task 5-d — parité 100 % avec les pages web suivantes :
//   apps/web-app/src/components/federis/FederisSubjectsPage.tsx       → Matières
//   apps/web-app/src/components/federis/FederisExamsPage.tsx          → Examens nationaux
//   apps/web-app/src/components/federis/FederisCentersPage.tsx        → Centres, salles & Surveillants
//   apps/web-app/src/components/federis/FederisCandidatesPage.tsx     → Candidats
//   apps/web-app/src/components/federis/FederisEpreuvesPage.tsx       → Épreuves et documents
//   apps/web-app/src/components/federis/FederisQuestionBankPage.tsx   → Banque d'épreuves
//
// Chaque section est un replica du flux web : mêmes libellés français,
// mêmes champs/validations de formulaires, mêmes confirmations destructives,
// mêmes gardes d'écriture (canWritePatronat — miroir de canWrite web) et
// mêmes exports backend (Excel via PatronatRepository.excelExport, PDF via
// ExportService.downloadAndShare / epreuvePdf). Seules les méthodes réellement
// présentes dans `patronat_repository.dart` sont appelées — aucun endpoint
// inventé (les manques sont documentés dans le rapport de tâche).
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../patronat_permissions.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Constantes & helpers partagés (miroir des libellés web)
// ─────────────────────────────────────────────────────────────────────────────

/// Ordre canonique des types d'examen (FederisSubjectsPage / FederisCandidatesPage).
const List<(String, String)> _kExamTypes = <(String, String)>[
  ('CEP', 'CEP'),
  ('BEPC', 'BEPC'),
  ('BAC', 'Baccalauréat'),
  ('CAP', 'CAP'),
];

String _examTypeLabel(String t) {
  for (final (String, String) e in _kExamTypes) {
    if (e.$1 == t) return e.$2;
  }
  return t;
}

/// Catégories « complètes » (éditeur d'épreuve — FederisEpreuvesPage.CATEGORIES).
const Map<String, String> _kCategoryFull = <String, String>{
  'CEP': 'CEP — Certificat d\'Études Primaires',
  'BEPC': 'BEPC — Brevet du Premier Cycle',
  'BAC': 'Baccalauréat',
  'CAP': 'CAP — Certificat d\'Aptitude Professionnelle',
};

/// Libellés des classes/campagnes (FederisExamsPage.LEVEL_LABELS, adaptés au
/// champ examType du modèle mobile qui n'expose pas `level`).
const Map<String, String> _kLevelLabels = <String, String>{
  'CEP': 'CM2 — CEP',
  'BEPC': '3ème — BEPC',
  'BAC': 'Terminale — Baccalauréat',
  'CAP': 'Terminale CAP — CAP',
};

/// Options du sélecteur « Classe / examen » du formulaire de création
/// (FederisExamsPage — le type est DÉRIVÉ du niveau sélectionné).
const Map<String, String> _kLevelOptions = <String, String>{
  'CM2': 'CM2 — CEP',
  '3EME': '3ème — BEPC',
  'TERMINALE': 'Terminale — Baccalauréat',
  'CAP': 'Terminale CAP — CAP (filières techniques)',
};

const Map<String, String> _kLevelToExamType = <String, String>{
  'CM2': 'CEP',
  '3EME': 'BEPC',
  'TERMINALE': 'BAC',
  'CAP': 'CAP',
};

/// EXAM_STATUS_LABELS (hooks/useFederisExams.ts).
const Map<String, String> _kExamStatusLabels = <String, String>{
  'DRAFT': 'Brouillon',
  'REGISTRATION_OPEN': 'Inscriptions ouvertes',
  'REGISTRATION_CLOSED': 'Inscriptions closes',
  'IN_PROGRESS': 'En cours',
  'COMPLETED': 'Terminé',
  'DELIBERATED': 'Délibéré',
  'RESULTS_PUBLISHED': 'Résultats publiés',
  'CANCELLED': 'Annulé',
  'ARCHIVED': 'Archivé',
};

const Map<String, String> _kStatusWordsFr = <String, String>{
  'results': 'résultats',
  'published': 'publié(s)',
  'deliberated': 'délibéré',
  'archived': 'archivé',
  'cancelled': 'annulé',
  'completed': 'terminé',
  'draft': 'brouillon',
  'registration': 'inscriptions',
  'open': 'ouvertes',
  'closed': 'closes',
  'in': 'en',
  'progress': 'cours',
};

/// Libellé lisible d'un statut — même algorithme que getExamStatusLabel web.
String _examStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '—';
  final String? direct =
      _kExamStatusLabels[status] ?? _kExamStatusLabels[status.toUpperCase()];
  if (direct != null) return direct;
  final List<String> words = status
      .toLowerCase()
      .split('_')
      .where((String w) => w.isNotEmpty)
      .map((String w) => _kStatusWordsFr[w] ?? w)
      .toList();
  final String label = words.join(' ');
  if (label.isEmpty) return status;
  return label[0].toUpperCase() + label.substring(1);
}

/// EXAM_STATUS_STYLES (bg, fg) — mêmes teintes tailwind que le web.
(Color, Color) _examStatusColors(String? status) {
  switch ((status ?? '').toUpperCase()) {
    case 'DRAFT':
      return (const Color(0xFFF3F4F6), const Color(0xFF1F2937));
    case 'REGISTRATION_OPEN':
      return (const Color(0xFFDBEAFE), const Color(0xFF1E40AF));
    case 'REGISTRATION_CLOSED':
      return (const Color(0xFFFEF9C3), const Color(0xFF854D0E));
    case 'IN_PROGRESS':
      return (const Color(0xFFDCFCE7), const Color(0xFF166534));
    case 'COMPLETED':
      return (const Color(0xFFF3E8FF), const Color(0xFF6B21A8));
    case 'DELIBERATED':
      return (const Color(0xFFCCFBF1), const Color(0xFF115E59));
    case 'RESULTS_PUBLISHED':
      return (const Color(0xFFD1FAE5), const Color(0xFF065F46));
    case 'CANCELLED':
      return (const Color(0xFFFEE2E2), const Color(0xFF991B1B));
    case 'ARCHIVED':
      return (const Color(0xFFF3F4F6), const Color(0xFF6B7280));
    default:
      return (const Color(0xFFF3F4F6), const Color(0xFF4B5563));
  }
}

/// CANDIDATE_STATUS_LABELS (FederisExamsPage).
const Map<String, String> _kCandidateStatusLabels = <String, String>{
  'REGISTERED': 'Inscrit',
  'WITHDRAWN': 'Retiré',
  'ABSENT': 'Absent',
  'PASSED': 'Admis',
  'FAILED': 'Ajourné',
};

(Color, Color) _candidateStatusColors(String? status) {
  switch ((status ?? '').toUpperCase()) {
    case 'WITHDRAWN':
      return (const Color(0xFFFEF2F2), const Color(0xFFB91C1C));
    case 'PASSED':
      return (const Color(0xFFDCFCE7), const Color(0xFF166534));
    case 'FAILED':
      return (const Color(0xFFFEE2E2), const Color(0xFFB91C1C));
    default:
      return (const Color(0xFFEFF6FF), const Color(0xFF1E40AF));
  }
}

String _candidateStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '—';
  return _kCandidateStatusLabels[status] ??
      _kCandidateStatusLabels[status.toUpperCase()] ??
      status;
}

/// Badges de statut de la banque d'épreuves (STATUS_BADGES web).
(Color, Color, String) _bankStatusBadge(String? status) {
  switch ((status ?? '').toUpperCase()) {
    case 'DRAFT':
      return (const Color(0xFFF1F5F9), const Color(0xFF475569), 'Brouillon');
    case 'VALIDATED':
      return (const Color(0xFFF0FDF4), const Color(0xFF15803D), 'Validé');
    case 'LOCKED':
      return (const Color(0xFFFEF2F2), const Color(0xFFB91C1C), 'Verrouillé');
    case 'ARCHIVED':
      return (const Color(0xFFF3F4F6), const Color(0xFF6B7280), 'Archivé');
    default:
      return (const Color(0xFFF3F4F6), const Color(0xFF4B5563),
          (status ?? '—').toString());
  }
}

/// Niveau d'accès d'une ressource de la banque (fallback des labels API web).
String _bankAccessLabel(String? access) {
  final String key = (access ?? '').trim();
  if (key.isEmpty) return '—';
  switch (key.toUpperCase()) {
    case 'RESTRICTED':
    case 'RESTREINT':
      return 'Accès restreint';
    case 'PUBLIC':
    case 'PUBLIC_':
      return 'Accès public';
    default:
      return key;
  }
}

/// Conversion minutes → libellé horaire (web lib/federis/duration.ts) :
/// 45 → « 45 min », 60 → « 1h », 90 → « 1h30 », 120 → « 2h ».
String _fedMinutesToHoursLabel(int minutes) {
  if (minutes <= 0) return '';
  final int h = minutes ~/ 60;
  final int m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '${h}h';
  return '${h}h${m.toString().padLeft(2, '0')}';
}

int? _fedParsePureMinutes(String raw) {
  final String v = raw.trim().replaceAll(',', '.');
  if (v.isEmpty) return null;
  final num? n = num.tryParse(v);
  if (n == null || n <= 0) return null;
  return n.round();
}

/// Indication de conversion en direct (« 120 » → « 2h »), null sinon.
String? _fedDurationInputHint(String raw) {
  final int? n = _fedParsePureMinutes(raw);
  if (n == null || n < 60) return null;
  return _fedMinutesToHoursLabel(n);
}

/// Normalisation au blur : « 120 » → « 2h », « 45 » → « 45 min ».
String _fedNormalizeDurationText(String raw) {
  final int? n = _fedParsePureMinutes(raw);
  if (n == null) return raw;
  return _fedMinutesToHoursLabel(n);
}

/// Date au format fr-FR (dd/MM/yyyy) — même rendu que toLocaleDateString web.
String _fedDateFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _fedDateIso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Nombre à la française (2.5 → « 2,5 » — même rendu que le web).
String _fedNumFr(num? v) {
  if (v == null) return '';
  return v.toString().replaceAll('.', ',');
}

/// Message d'erreur serveur (err.response.data.message — même extraction web).
String _fedErrMsg(Object error, String fallback) {
  if (error is DioException) {
    final dynamic data = error.response?.data;
    if (data is Map) {
      final dynamic msg = data['message'];
      if (msg is List && msg.isNotEmpty) {
        return msg.map((dynamic e) => e.toString()).join(' ');
      }
      if (msg is String && msg.isNotEmpty) return msg;
    }
  }
  return fallback;
}

String _examPickerLabel(FederisExam e) {
  final String title = (e.label != null && e.label!.isNotEmpty)
      ? '${e.examType} — ${e.label}'
      : e.examType;
  return '$title (${_examStatusLabel(e.status)})';
}

String _examRowTitle(FederisExam e) {
  if (e.label != null && e.label!.isNotEmpty) return e.label!;
  return e.session == null || e.session!.isEmpty
      ? e.examType
      : '${e.examType} ${e.session}';
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets UI partagés (transposition des classes tailwind fed-card /
// fed-btn-navy / fed-btn-gold / fed-input-light du portail web)
// ─────────────────────────────────────────────────────────────────────────────

const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kNavy = kFederisNavy900;

/// fed-card — carte blanche à bordure grise, comme le portail web.
class _FedCard extends StatelessWidget {
  const _FedCard({required this.child, this.padding, this.color});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: child,
    );
  }
}

/// Bandeau message (notice verte / erreur rouge — mêmes teintes que le web).
class _FedBanner extends StatelessWidget {
  const _FedBanner({required this.text, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
        border: Border.all(
            color: error ? const Color(0xFFFECACA) : const Color(0xFFA7F3D0)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: error ? const Color(0xFF991B1B) : const Color(0xFF065F46),
        ),
      ),
    );
  }
}

/// Label de champ (text-[10px] font-bold uppercase text-slate-400).
class _FedLabel extends StatelessWidget {
  const _FedLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: _kSlate400,
        ),
      ),
    );
  }
}

/// fed-input-light — champ de saisie (même rendu dense que le web).
class _FedField extends StatelessWidget {
  const _FedField({
    required this.label,
    required this.controller,
    this.hint,
    this.enabled = true,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
    this.onBlur,
    this.error,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final bool enabled;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onBlur;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _FedLabel(label),
        TextField(
          controller: controller,
          enabled: enabled,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
                fontSize: 12.5, color: Color(0xFFCBD5E1)),
            isDense: true,
            filled: true,
            fillColor: enabled ? Colors.white : const Color(0xFFF8FAFC),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            errorText: error,
          ),
        ),
      ],
    );
  }
}

/// Sélecteur fed-input-light.
class _FedDropdown extends StatelessWidget {
  const _FedDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final List<(String, String)> items;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _FedLabel(label),
        DropdownButtonFormField<String>(
          value: value,
          isExpanded: true,
          onChanged: enabled ? onChanged : null,
          style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: enabled ? Colors.white : const Color(0xFFF8FAFC),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
          ),
          items: items
              .map(
                ((String, String) e) => DropdownMenuItem<String>(
                  value: e.$1,
                  child: Text(e.$2, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

/// Champ date (input type=date web → showDatePicker mobile).
class _FedDateField extends StatelessWidget {
  const _FedDateField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;

  Future<void> _pick(BuildContext ctx) async {
    final DateTime initial = DateTime.tryParse(value ?? '') ?? DateTime.now();
    final DateTime? d = await showDatePicker(
      context: ctx,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) onChanged(_fedDateIso(d));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _FedLabel(label),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _pick(context),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.calendar_today,
                    size: 15, color: _kSlate500),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _fedDateFr(value),
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// fed-btn-navy / fed-btn-gold — boutons d'action principaux du web.
class _FedButton extends StatelessWidget {
  const _FedButton({
    required this.label,
    this.onPressed,
    this.gold = false,
    this.busy = false,
    this.icon,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool gold;
  final bool busy;
  final IconData? icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color bg = danger
        ? const Color(0xFFDC2626)
        : (gold ? kFederisGold500 : _kNavy);
    final Color fg = gold ? _kNavy : Colors.white;
    final bool disabled = busy || onPressed == null;
    return Material(
      color: disabled ? bg.withValues(alpha: 0.5) : bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: disabled ? null : onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: fg),
                )
              else if (icon != null)
                Icon(icon, size: 15, color: fg),
              if (busy || icon != null) const SizedBox(width: 7),
              Text(
                label.toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bouton secondaire bordé (bg-white border … du web).
class _FedOutlineButton extends StatelessWidget {
  const _FedOutlineButton({
    required this.label,
    this.onPressed,
    this.busy = false,
    this.icon,
    this.color = _kNavy,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bool disabled = busy || onPressed == null;
    return Material(
      color: disabled ? const Color(0xFFF8FAFC) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: disabled ? null : onPressed,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: const Color(0xFFCBD5E1).withValues(alpha: 0.8)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: color),
                )
              else if (icon != null)
                Icon(icon, size: 15, color: color),
              if (busy || icon != null) const SizedBox(width: 7),
              Text(
                label.toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: disabled ? _kSlate400 : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Petite pastille (chips code, série, statut…).
class _FedChip extends StatelessWidget {
  const _FedChip(this.label, {this.bg, this.fg, this.mono = false});

  final String label;
  final Color? bg;
  final Color? fg;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg ?? const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: (bg ?? const Color(0xFFEFF6FF))
                .withValues(alpha: 0.0)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          fontFamily: mono ? 'monospace' : null,
          color: fg ?? const Color(0xFF1E3A8A),
        ),
      ),
    );
  }
}

/// Badge de statut d'examen (getExamStatusStyles web).
class _FedStatusChip extends StatelessWidget {
  const _FedStatusChip(this.status);

  final String? status;

  @override
  Widget build(BuildContext context) {
    final (Color, Color) c = _examStatusColors(status);
    return _FedChip(_examStatusLabel(status), bg: c.$1, fg: c.$2);
  }
}

/// Titre de bloc interne (text-sm font-bold text-blue-900 uppercase).
class _FedSectionTitle extends StatelessWidget {
  const _FedSectionTitle(this.text, {this.subtitle});

  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          text.toUpperCase(),
          style: const TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w800, color: _kNavy),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: const TextStyle(fontSize: 11, color: _kSlate500),
          ),
        ],
      ],
    );
  }
}

/// Badge « Module … » doré au-dessus des titres (fed-badge web).
class _FedBadge extends StatelessWidget {
  const _FedBadge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: kFederisGold500.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: Color(0xFF854D0E),
        ),
      ),
    );
  }
}

/// État vide (icône + message + sous-texte).
class _FedEmpty extends StatelessWidget {
  const _FedEmpty({required this.message, this.sub, this.icon = Icons.inbox});

  final String message;
  final String? sub;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return _FedCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 34, color: const Color(0xFFCBD5E1)),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF475569)),
          ),
          if (sub != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              sub!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: _kSlate500),
            ),
          ],
        ],
      ),
    );
  }
}

/// Onglets CEP | BEPC | Baccalauréat | CAP (+ « Toutes » pour les examens).
class _FedTypeTabs extends StatelessWidget {
  const _FedTypeTabs({
    required this.active,
    required this.onSelect,
    this.counts = const <String, int>{},
    this.includeAll = false,
  });

  final String active;
  final ValueChanged<String> onSelect;
  final Map<String, int> counts;
  final bool includeAll;

  Widget _tab(String id, String label) {
    final bool isActive = active == id;
    final int count = counts[id] ?? 0;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => onSelect(id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: isActive ? _kNavy : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isActive ? _kNavy : const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: isActive ? Colors.white : _kSlate600,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isActive
                    ? Colors.white.withValues(alpha: 0.2)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: isActive ? Colors.white : _kSlate500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        if (includeAll) _tab('ALL', 'Toutes'),
        for (final (String, String) t in _kExamTypes) _tab(t.$1, t.$2),
      ],
    );
  }
}

/// Sélecteur de campagne partagé (Centres / Candidats — pattern web).
class _FedExamPicker extends StatelessWidget {
  const _FedExamPicker({
    required this.exams,
    required this.value,
    required this.onChanged,
    this.loading = false,
  });

  final List<FederisExam> exams;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return _FedCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          const Text('EXAMEN',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: _kSlate400)),
          const SizedBox(width: 12),
          Expanded(
            child: loading
                ? const Text('Chargement…',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _kSlate400))
                : exams.isEmpty
                    ? const Text(
                        'Aucun examen — créez d\'abord une campagne.',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _kSlate400))
                    : DropdownButtonFormField<String>(
                        value: value,
                        isExpanded: true,
                        onChanged: onChanged,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _kNavy),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                                color: Color(0xFFE2E8F0)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(
                                color: _kNavy.withValues(alpha: 0.5)),
                          ),
                        ),
                        items: exams
                            .map(
                              (FederisExam e) => DropdownMenuItem<String>(
                                value: e.id,
                                child: Text(_examPickerLabel(e),
                                    overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                      ),
          ),
        ],
      ),
    );
  }
}

/// Mini statistique (KPI compact des bandeaux web).
class _FedMiniStat extends StatelessWidget {
  const _FedMiniStat({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F9FC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color ?? _kNavy)),
            const SizedBox(height: 2),
            Text(label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _kSlate400)),
          ],
        ),
      ),
    );
  }
}

/// Chargement générique d'une section.
class _FedLoading extends StatelessWidget {
  const _FedLoading({this.label = 'Chargement…'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: <Widget>[
          const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4)),
          const SizedBox(height: 12),
          Text(label,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _kSlate400)),
        ],
      ),
    );
  }
}

/// Confirmation destructive (pattern ConfirmModal web — pas de window.confirm).
Future<bool> _fedConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Supprimer',
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(title,
          style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Color(0xFFB91C1C))),
      content: Text(message,
          style: const TextStyle(fontSize: 13, height: 1.5)),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(confirmLabel,
              style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFDC2626))),
        ),
      ],
    ),
  );
  return ok == true;
}

// ─────────────────────────────────────────────────────────────────────────────
// Préparation des épreuves — payload /federis/subjects/readiness (web).
// ─────────────────────────────────────────────────────────────────────────────

class _FedReadinessAttached {
  final String sourceSubjectId;
  final bool hasPaper;
  const _FedReadinessAttached(this.sourceSubjectId, this.hasPaper);
}

class _FedReadinessExam {
  final String examId;
  final String code;
  final String name;
  final String examType;
  final int subjectsCount;
  final int missingCount;
  final bool ready;
  final List<String> missingNames;
  final int unattachedCount;
  final List<_FedReadinessAttached> subjects;
  const _FedReadinessExam({
    required this.examId,
    required this.code,
    required this.name,
    required this.examType,
    required this.subjectsCount,
    required this.missingCount,
    required this.ready,
    required this.missingNames,
    required this.unattachedCount,
    required this.subjects,
  });
}

class _FedReadiness {
  final int launchedExams;
  final int totalMissing;
  final bool allReady;
  final List<_FedReadinessExam> exams;
  const _FedReadiness({
    required this.launchedExams,
    required this.totalMissing,
    required this.allReady,
    required this.exams,
  });

  static _FedReadiness? parse(Map<String, dynamic>? j) {
    if (j == null) return null;
    final List<_FedReadinessExam> exams = listOf(j['exams'])
        .map((Map<String, dynamic> e) => _FedReadinessExam(
              examId: (e['examId'] ?? '').toString(),
              code: sOf(e['code']) ?? '',
              name: sOf(e['name']) ?? '',
              examType: sOf(e['examType']) ?? '',
              subjectsCount: iOf(e['subjectsCount']),
              missingCount: iOf(e['missingCount']),
              ready: bOf(e['ready']),
              missingNames: listOf(e['missing'])
                  .map((Map<String, dynamic> m) => sOf(m['name']) ?? '')
                  .where((String n) => n.isNotEmpty)
                  .toList(),
              unattachedCount: listOf(e['catalogUnattached']).length,
              subjects: listOf(e['subjects'])
                  .map((Map<String, dynamic> s) => _FedReadinessAttached(
                        sOf(s['sourceSubjectId']) ?? '',
                        bOf(s['hasPaper']),
                      ))
                  .where((_FedReadinessAttached a) => a.sourceSubjectId.isNotEmpty)
                  .toList(),
            ))
        .toList();
    return _FedReadiness(
      launchedExams: iOf(j['launchedExams']),
      totalMissing: iOf(j['totalMissing']),
      allReady: bOf(j['allReady']),
      exams: exams,
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 1. MATIÈRES — replica FederisSubjectsPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatSubjectsSection extends ConsumerStatefulWidget {
  const PatronatSubjectsSection({super.key});

  @override
  ConsumerState<PatronatSubjectsSection> createState() =>
      _PatronatSubjectsSectionState();
}

class _PatronatSubjectsSectionState
    extends ConsumerState<PatronatSubjectsSection> {
  PatronatRepository? _repo;
  List<CatalogSubject> _subjects = const <CatalogSubject>[];
  _FedReadiness? _readiness;
  bool _loading = true;
  bool _working = false;
  String _activeType = 'CEP';
  String _activeSeries = '__ALL__';
  String _search = '';
  final Set<String> _selected = <String>{};

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canManage => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  bool get _showSeries => _activeType == 'BAC' || _activeType == 'CAP';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      repo.subjects(),
      repo.subjectsReadiness(),
    ]);
    if (!mounted) return;
    setState(() {
      _subjects = out[0] as List<CatalogSubject>;
      _readiness = _FedReadiness.parse(out[1] as Map<String, dynamic>?);
      _loading = false;
    });
  }

  Map<String, int> get _typeCounts {
    final Map<String, int> counts = <String, int>{};
    for (final CatalogSubject s in _subjects) {
      counts[s.examType] = (counts[s.examType] ?? 0) + 1;
    }
    return counts;
  }

  List<(String, int)> get _seriesChips {
    final Map<String, int> map = <String, int>{};
    for (final CatalogSubject s
        in _subjects.where((CatalogSubject x) => x.examType == _activeType)) {
      final String key = (s.series ?? '').trim();
      map[key] = (map[key] ?? 0) + 1;
    }
    final List<MapEntry<String, int>> entries = map.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
          a.key.compareTo(b.key));
    return entries
        .map((MapEntry<String, int> e) => (e.key, e.value))
        .toList();
  }

  List<CatalogSubject> get _filtered {
    Iterable<CatalogSubject> rows =
        _subjects.where((CatalogSubject s) => s.examType == _activeType);
    if (_showSeries && _activeSeries != '__ALL__') {
      rows = rows.where((CatalogSubject s) => (s.series ?? '') == _activeSeries);
    }
    final String q = _search.trim().toLowerCase();
    if (q.isNotEmpty) {
      rows = rows.where((CatalogSubject s) =>
          s.name.toLowerCase().contains(q) ||
          (s.series ?? '').toLowerCase().contains(q));
    }
    return rows.toList();
  }

  /// Signal « épreuves à préparer » d'une matière (vert/orange/neutre).
  (String, int) _signalOf(CatalogSubject subject) {
    final List<_FedReadinessExam> exams = _readiness?.exams
            .where((_FedReadinessExam e) => e.examType == _activeType)
            .toList() ??
        const <_FedReadinessExam>[];
    if (exams.isEmpty) return ('idle', 0);
    int used = 0;
    bool allReady = true;
    for (final _FedReadinessExam exam in exams) {
      for (final _FedReadinessAttached a in exam.subjects) {
        if (a.sourceSubjectId == subject.id) {
          used += 1;
          if (!a.hasPaper) allReady = false;
        }
      }
    }
    if (used == 0) return ('idle', 0);
    return (allReady ? 'ready' : 'missing', used);
  }

  _FedReadinessExam? _examForExamType() {
    for (final _FedReadinessExam e in _readiness?.exams ?? const <_FedReadinessExam>[]) {
      if (e.examType == _activeType) return e;
    }
    return null;
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  Future<void> _syncExam(String examId) async {
    setState(() => _working = true);
    try {
      await repo.syncExamSubjects(examId);
      _toast('Catalogue synchronisé.');
      await _load(silent: true);
    } catch (e) {
      _toast(_fedErrMsg(e, 'Synchronisation impossible.'), error: true);
    }
    if (mounted) setState(() => _working = false);
  }

  Future<void> _openForm({CatalogSubject? existing}) async {
    final bool showSer = _showSeries;
    final TextEditingController code = TextEditingController();
    final TextEditingController series = TextEditingController(
        text: existing?.series ?? (_activeType == 'BAC' ? 'A1' : ''));
    final TextEditingController name =
        TextEditingController(text: existing?.name ?? '');
    final TextEditingController coef = TextEditingController(
        text: _fedNumFr(existing?.coefficient ?? 1));
    final TextEditingController maxScore = TextEditingController(text: '20');
    final TextEditingController duration = TextEditingController();
    final TextEditingController desc = TextEditingController();
    String? formError;
    bool working = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dctx) => StatefulBuilder(
        builder: (BuildContext bctx, void Function(void Function()) setD) {
          Future<void> submit() async {
            final String c = code.text.trim().toUpperCase();
            final String n = name.text.trim();
            if (c.isEmpty || n.isEmpty) {
              setD(() => formError = 'Code et intitulé obligatoires.');
              return;
            }
            setD(() {
              working = true;
              formError = null;
            });
            final Map<String, dynamic> payload = <String, dynamic>{
              'examType': _activeType,
              'series': showSer ? series.text.trim().toUpperCase() : '',
              'code': c,
              'name': n,
              'coefficient':
                  num.tryParse(coef.text.trim().replaceAll(',', '.')) ?? 1,
              'maxScore':
                  num.tryParse(maxScore.text.trim().replaceAll(',', '.')) ?? 20,
              if (_fedParsePureMinutes(duration.text) != null)
                'duration': _fedParsePureMinutes(duration.text),
              if (desc.text.trim().isNotEmpty) 'description': desc.text.trim(),
            };
            try {
              if (existing == null) {
                await repo.createSubject(payload);
                _toast('Matière « $n » ajoutée au catalogue ${_examTypeLabel(_activeType)}.');
              } else {
                await repo.updateSubject(existing.id, payload);
                _toast('Matière « $n » mise à jour.');
              }
              if (bctx.mounted) Navigator.of(bctx).pop();
              await _load(silent: true);
            } catch (e) {
              setD(() {
                working = false;
                formError = _fedErrMsg(e, 'Enregistrement impossible.');
              });
            }
          }

          return Dialog(
            backgroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: const BoxDecoration(
                        border:
                            Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
                      ),
                      child: Text(
                        existing == null
                            ? 'NOUVELLE MATIÈRE — ${_examTypeLabel(_activeType).toUpperCase()}'
                            : 'MODIFIER LA MATIÈRE',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (formError != null) ...<Widget>[
                            _FedBanner(text: formError!, error: true),
                            const SizedBox(height: 12),
                          ],
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: _FedField(
                                  label: 'Code *',
                                  controller: code,
                                  hint: 'MATH',
                                  enabled: existing == null,
                                ),
                              ),
                              if (showSer) ...<Widget>[
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _FedField(
                                    label: 'Série / filière',
                                    controller: series,
                                    hint: 'A1, A2, C, D…',
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Intitulé *',
                            controller: name,
                            hint: 'Mathématiques',
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: _FedField(
                                  label: 'Coefficient',
                                  controller: coef,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _FedField(
                                  label: 'Barème',
                                  controller: maxScore,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    _FedField(
                                      label: 'Durée (min)',
                                      controller: duration,
                                      hint: '120',
                                      keyboardType: TextInputType.number,
                                      onChanged: (_) => setD(() {}),
                                    ),
                                    ValueListenableBuilder<TextEditingValue>(
                                      valueListenable: duration,
                                      builder: (BuildContext c2,
                                          TextEditingValue v, _) {
                                        final String? hint =
                                            _fedDurationInputHint(v.text);
                                        if (hint == null) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: Text(
                                            'Soit $hint sur l\'épreuve',
                                            style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF047857)),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Description',
                            controller: desc,
                            hint: 'Précisions éventuelles (optionnel)',
                            maxLines: 2,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: const BoxDecoration(
                        border:
                            Border(top: BorderSide(color: Color(0xFFF1F5F9))),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.of(bctx).pop(),
                            child: const Text('Annuler'),
                          ),
                          const SizedBox(width: 8),
                          _FedButton(
                            label: existing == null
                                ? 'Ajouter au catalogue'
                                : 'Enregistrer',
                            busy: working,
                            onPressed: submit,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _deleteOne(CatalogSubject s) async {
    final bool ok = await _fedConfirm(
      context,
      title: 'Confirmer la suppression',
      message: 'Supprimer « ${s.name} » du catalogue ? Les matières déjà '
          'attachées à un examen lancé ne sont pas touchées.',
    );
    if (!ok) return;
    try {
      await repo.deleteSubject(s.id);
      _toast('Matière supprimée.');
      await _load(silent: true);
    } catch (e) {
      _toast(_fedErrMsg(e, 'Suppression impossible.'), error: true);
    }
  }

  Future<void> _deleteMany() async {
    final int n = _selected.length;
    final bool ok = await _fedConfirm(
      context,
      title: 'Confirmer la suppression',
      message: 'Supprimer $n matière(s) du catalogue ? Les épreuves liées '
          'conserveront leur intitulé, et les matières déjà attachées à un '
          'examen lancé ne sont pas touchées.',
    );
    if (!ok) return;
    setState(() => _working = true);
    int deleted = 0;
    for (final String id in _selected) {
      try {
        await repo.deleteSubject(id);
        deleted += 1;
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _selected.clear();
        _working = false;
      });
    }
    _toast(deleted > 0
        ? '$deleted matière(s) supprimée(s).'
        : 'Aucune matière supprimée.');
    await _load(silent: true);
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _subjectRow(CatalogSubject s) {
    final (String, int) signal = _signalOf(s);
    final bool isSelected = _selected.contains(s.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isSelected
            ? const Color(0xFFEFF6FF).withValues(alpha: 0.5)
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_canManage)
            Checkbox(
              value: isSelected,
              visualDensity: VisualDensity.compact,
              activeColor: _kNavy,
              onChanged: (bool? v) => setState(() {
                if (v == true) {
                  _selected.add(s.id);
                } else {
                  _selected.remove(s.id);
                }
              }),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        s.name,
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy),
                      ),
                    ),
                    Text(
                      'coef. ${_fedNumFr(s.coefficient)}',
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFB45309)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (_showSeries)
                      _FedChip(
                        (s.series ?? '').isEmpty
                            ? 'Commun'
                            : s.series!.toUpperCase(),
                        bg: const Color(0xFFF1F5F9),
                        fg: _kSlate500,
                      ),
                    _FedChip(
                      s.isActive ? 'Actif' : 'Inactif',
                      bg: s.isActive
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFF1F5F9),
                      fg: s.isActive
                          ? const Color(0xFF166534)
                          : _kSlate500,
                    ),
                    if (signal.$1 == 'idle')
                      Text('Hors campagne',
                          style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFFCBD5E1)
                                  .withValues(alpha: 1.0)))
                    else
                      _FedChip(
                        signal.$1 == 'ready' ? 'Épreuve prête' : 'À préparer',
                        bg: signal.$1 == 'ready'
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEF3C7),
                        fg: signal.$1 == 'ready'
                            ? const Color(0xFF166534)
                            : const Color(0xFFB45309),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_canManage) ...<Widget>[
            IconButton(
              tooltip: 'Modifier',
              icon: const Icon(Icons.edit_outlined,
                  size: 18, color: _kSlate500),
              onPressed: () => _openForm(existing: s),
            ),
            IconButton(
              tooltip: 'Supprimer',
              icon: const Icon(Icons.delete_outline,
                  size: 18, color: _kSlate500),
              onPressed: () => _deleteOne(s),
            ),
          ],
        ],
      ),
    );
  }

  Widget _readinessBanner() {
    final _FedReadiness? r = _readiness;
    if (r == null || r.launchedExams == 0) return const SizedBox.shrink();
    final bool allReady = r.allReady;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: allReady
            ? const Color(0xFFECFDF5)
            : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: allReady
                ? const Color(0xFFA7F3D0)
                : const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                allReady
                    ? Icons.check_circle_outline
                    : Icons.warning_amber_rounded,
                size: 20,
                color: allReady
                    ? const Color(0xFF059669)
                    : const Color(0xFFD97706),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      allReady
                          ? 'Toutes les épreuves des examens lancés sont préparées — tout est au vert.'
                          : '${r.totalMissing} épreuve(s) à préparer sur ${r.launchedExams} examen(s) officiellement lancé(s).',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: allReady
                              ? const Color(0xFF064E3B)
                              : const Color(0xFF78350F)),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Les matières attachées à un examen lancé doivent avoir leur épreuve dans le module Épreuves et documents — le signal passe au vert dès que chaque matière est couverte.',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF475569)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final _FedReadinessExam exam in r.exams) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: exam.ready
                        ? const Color(0xFFA7F3D0)
                        : const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '${exam.code} — ${exam.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy),
                            ),
                            Text(
                              '${exam.subjectsCount} matière(s) · ${exam.ready ? 'épreuves complètes' : '${exam.missingCount} sans épreuve'}',
                              style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kSlate400),
                            ),
                          ],
                        ),
                      ),
                      _FedChip(
                        exam.ready ? 'Vert' : 'À préparer',
                        bg: exam.ready
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEF3C7),
                        fg: exam.ready
                            ? const Color(0xFF166534)
                            : const Color(0xFFB45309),
                      ),
                    ],
                  ),
                  if (!exam.ready && exam.missingNames.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(
                      'À préparer : ${exam.missingNames.take(6).join(', ')}'
                      '${exam.missingNames.length > 6 ? '… (+${exam.missingNames.length - 6})' : ''}',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF92400E)),
                    ),
                  ],
                  if (exam.unattachedCount > 0 &&
                      _canManage &&
                      exam.examType == _activeType) ...<Widget>[
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${exam.unattachedCount} matière(s) du catalogue non rattachée(s)',
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _kSlate500),
                          ),
                        ),
                        _FedButton(
                          label: 'Synchroniser',
                          busy: _working,
                          onPressed: () => _syncExam(exam.examId),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<CatalogSubject> filtered = _filtered;
    final _FedReadinessExam? activeReadiness = _examForExamType();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module matières'),
        PatronatSectionHeader(
          title: 'Matières des examens',
          subtitle:
              'Matières à examiner pour chaque examen, avec coefficients et barèmes.',
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: PatronatKpiCard(
                label: 'Matières',
                value: '${_subjects.length}',
                icon: Icons.menu_book,
              ),
            ),
            if (_readiness != null) ...<Widget>[
              const SizedBox(width: 10),
              Expanded(
                child: PatronatKpiCard(
                  label: _readiness!.allReady
                      ? 'Tout prêt'
                      : 'Épreuves à préparer',
                  value: _readiness!.allReady ? '✓' : '${_readiness!.totalMissing}',
                  icon: _readiness!.allReady
                      ? Icons.check_circle_outline
                      : Icons.warning_amber_rounded,
                  color: _readiness!.allReady
                      ? const Color(0xFF059669)
                      : const Color(0xFFD97706),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        _readinessBanner(),
        const SizedBox(height: 14),
        // ── Onglets de type : CEP | BEPC | BAC | CAP ────────────────────────
        _FedTypeTabs(
          active: _activeType,
          counts: _typeCounts,
          onSelect: (String t) => setState(() {
            _activeType = t;
            _activeSeries = '__ALL__';
            _selected.clear();
          }),
        ),
        const SizedBox(height: 10),
        // ── Chips de série (BAC / CAP) ───────────────────────────────────────
        if (_showSeries && _seriesChips.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              const Text('SÉRIE / FILIÈRE',
                  style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate400)),
              for (final (String, int) chip in _seriesChips)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _activeSeries = chip.$1),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: _activeSeries == chip.$1
                          ? const Color(0xFFEFF6FF)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                          color: _activeSeries == chip.$1
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFFE2E8F0)),
                    ),
                    child: Text(
                      '${chip.$1.isEmpty ? 'Tronc commun' : chip.$1} (${chip.$2})',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _activeSeries == chip.$1
                              ? _kNavy
                              : _kSlate500),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 14),
        // ── Barre d'actions ─────────────────────────────────────────────────
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Rechercher une matière (nom, code)…',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 10),
                ),
              ),
              if (_canManage) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _FedButton(
                        label: 'Nouvelle matière',
                        icon: Icons.add,
                        onPressed: () => _openForm(),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Barre de suppression en lot ─────────────────────────────────────
        if (_selected.isNotEmpty && _canManage)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _kNavy,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${_selected.length} matière(s) sélectionnée(s)',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _selected.clear()),
                  child: const Text('Annuler',
                      style: TextStyle(color: Colors.white70, fontSize: 11)),
                ),
                const SizedBox(width: 4),
                _FedButton(
                  label: 'Supprimer la sélection',
                  danger: true,
                  busy: _working,
                  onPressed: _deleteMany,
                ),
              ],
            ),
          ),
        // ── Catalogue ───────────────────────────────────────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: const BoxDecoration(
                  border: Border(
                      bottom: BorderSide(color: Color(0xFFEFF6FF))),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'CATALOGUE — ${_examTypeLabel(_activeType).toUpperCase()}'
                        '${_showSeries && _activeSeries != '__ALL__' ? '  ·  série ${_activeSeries.isEmpty ? 'tronc commun' : _activeSeries}' : ''}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: _kNavy),
                      ),
                    ),
                    Text(
                      '${filtered.length} matière(s)',
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400),
                    ),
                  ],
                ),
              ),
              if (_loading)
                const _FedLoading(label: 'Chargement du catalogue…')
              else if (filtered.isEmpty)
                _FedEmpty(
                  icon: Icons.menu_book,
                  message: 'Aucune matière pour ${_examTypeLabel(_activeType)}'
                      '${_showSeries && _activeSeries != '__ALL__' ? ' — série ${_activeSeries}' : ''}',
                  sub: _canManage
                      ? 'Ajoutez vos matières manuellement avec « Nouvelle matière ».'
                      : 'Aucune matière paramétrée pour ce type d\'examen.',
                )
              else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: filtered
                        .map((CatalogSubject s) => _subjectRow(s))
                        .toList(),
                  ),
                ),
              if (activeReadiness != null &&
                  activeReadiness.unattachedCount > 0 &&
                  !_canManage)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '${activeReadiness.unattachedCount} matière(s) du catalogue non rattachée(s) à l\'examen lancé.',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: _kSlate500),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 2. EXAMENS NATIONAUX — replica FederisExamsPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatExamsSection extends ConsumerStatefulWidget {
  const PatronatExamsSection({super.key});

  @override
  ConsumerState<PatronatExamsSection> createState() =>
      _PatronatExamsSectionState();
}

class _PatronatExamsSectionState extends ConsumerState<PatronatExamsSection> {
  PatronatRepository? _repo;
  List<FederisExam> _exams = const <FederisExam>[];
  bool _loading = true;
  bool _creating = false;
  String _activeTab = 'ALL';
  bool _showCreate = false;
  String? _level = 'CM2';
  String? _startDate;
  String? _endDate;
  String? _formError;

  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();

  // Vue « listes officielles par école »
  String? _listsExamId;
  Map<String, dynamic>? _schoolLists;
  bool _listsLoading = false;
  String? _listsError;

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canOrganize => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<FederisExam> exams = await repo.exams();
    if (!mounted) return;
    setState(() {
      _exams = exams;
      _loading = false;
    });
  }

  List<FederisExam> get _filteredExams {
    if (_activeTab == 'ALL') return _exams;
    return _exams
        .where((FederisExam e) => e.examType == _activeTab)
        .toList();
  }

  int _tabCount(String tabId) {
    if (tabId == 'ALL') return _exams.length;
    return _exams.where((FederisExam e) => e.examType == tabId).length;
  }

  // ── Création ──────────────────────────────────────────────────────────────

  Future<void> _createExam() async {
    final String code = _codeCtrl.text.trim();
    final String name = _nameCtrl.text.trim();
    if (code.isEmpty || name.isEmpty || _startDate == null || _endDate == null) {
      setState(() => _formError = 'Code, nom et dates sont obligatoires.');
      return;
    }
    setState(() {
      _creating = true;
      _formError = null;
    });
    final FederisExam? created = await repo.createExam(<String, dynamic>{
      'code': code,
      'name': name,
      'level': _level ?? 'CM2',
      'startDate': _startDate,
      'endDate': _endDate,
      'examType': _kLevelToExamType[_level ?? 'CM2'] ?? 'CEP',
    });
    if (!mounted) return;
    if (created == null) {
      setState(() {
        _creating = false;
        _formError = 'Création impossible.';
      });
      return;
    }
    setState(() {
      _creating = false;
      _showCreate = false;
      _codeCtrl.clear();
      _nameCtrl.clear();
      _level = 'CM2';
      _startDate = null;
      _endDate = null;
    });
    _toast('Examen créé.');
    await _load();
  }

  Future<void> _changeStatus(FederisExam exam, String status) async {
    try {
      await repo.updateExam(exam.id, <String, dynamic>{'status': status});
      _toast('Statut mis à jour : ${_examStatusLabel(status)}.');
      await _load();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Modification impossible.'), error: true);
    }
  }

  // ── Listes officielles par école ──────────────────────────────────────────

  Future<void> _openSchoolLists(String examId) async {
    setState(() {
      _listsExamId = examId;
      _schoolLists = null;
      _listsError = null;
      _listsLoading = true;
    });
    final Map<String, dynamic>? d = await repo.schoolLists(examId);
    if (!mounted) return;
    setState(() {
      _schoolLists = d;
      _listsLoading = false;
      if (d == null) {
        _listsError = 'Impossible de charger les listes officielles.';
      }
    });
  }

  void _closeSchoolLists() {
    setState(() {
      _listsExamId = null;
      _schoolLists = null;
      _listsError = null;
    });
  }

  // ── Rendu des listes officielles ──────────────────────────────────────────

  Widget _studentRow(Map<String, dynamic> st) {
    final String? gender = sOf(st['gender']);
    final String? dob = sOf(st['dateOfBirth']);
    final String? centerCode = sOf(
        (st['center'] as Map<String, dynamic>?)?['code'] ?? st['centerCode']);
    final (Color, Color) stColors = _candidateStatusColors(sOf(st['status']));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${sOf(st['lastName']) ?? ''} ${sOf(st['firstName']) ?? ''}'
                  '${gender != null && gender.isNotEmpty ? '  (${gender == 'F' ? 'F' : 'M'})' : ''}',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155)),
                ),
                Text(
                  '${sOf(st['schoolClass']) ?? '—'}'
                  '${(sOf(st['series']) ?? '').isNotEmpty ? '  ·  Série ${sOf(st['series'])}' : ''}'
                  '  ·  Né(e) le ${_fedDateFr(dob)}',
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Mat. ${sOf(st['matricule']) ?? '—'}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1E40AF)),
                ),
                Text(
                  'Table ${sOf(st['tableNumber']) ?? '—'}'
                  '${centerCode != null ? '  ·  Centre $centerCode' : ''}',
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          _FedChip(
            _candidateStatusLabel(sOf(st['status'])),
            bg: stColors.$1,
            fg: stColors.$2,
          ),
        ],
      ),
    );
  }

  Widget _schoolCard(Map<String, dynamic> school) {
    final List<Map<String, dynamic>> students =
        listOf(school['students']);
    final bool hasSeries = bOf(_schoolLists?['hasSeries']);
    final String name = sOf(school['name']) ?? 'École';
    final String meta = <String>[
      sOf(school['city']),
      sOf(school['department']),
      sOf(school['phone']),
      sOf(school['email']),
    ].where((String? v) => v != null && v.isNotEmpty).join(' · ');

    // Groupement PAR SÉRIE pour le baccalauréat (jamais de mélange).
    Map<String, List<Map<String, dynamic>>> groups =
        <String, List<Map<String, dynamic>>>{};
    if (hasSeries) {
      for (final Map<String, dynamic> st in students) {
        final String key = (sOf(st['series']) ?? '').isEmpty
            ? 'NON PRECISEE'
            : sOf(st['series'])!;
        (groups[key] ??= <Map<String, dynamic>>[]).add(st);
      }
      final List<String> keys = groups.keys.toList()..sort();
      keys.sort((String a, String b) {
        if (a == 'NON PRECISEE') return 1;
        if (b == 'NON PRECISEE') return -1;
        return 0;
      });
      groups = <String, List<Map<String, dynamic>>>{
        for (final String k in keys) k: groups[k]!,
      };
    }

    return _FedCard(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              border: Border(
                  bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _kNavy,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    name.length >= 2
                        ? name.substring(0, 2).toUpperCase()
                        : name.toUpperCase(),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(name,
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy)),
                          ),
                          if (sOf(school['schoolTenantId']) == null)
                            _FedChip('Saisie patronat',
                                bg: const Color(0xFFF1F5F9),
                                fg: _kSlate600),
                        ],
                      ),
                      Text(
                        meta.isEmpty ? 'Informations non partagées' : meta,
                        style: const TextStyle(
                            fontSize: 10.5, color: _kSlate400),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border:
                        Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    '${students.length} candidat${students.length > 1 ? 's' : ''}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _kNavy),
                  ),
                ),
              ],
            ),
          ),
          if (students.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Aucun candidat transmis par cette école.',
                  style: TextStyle(fontSize: 11.5, color: _kSlate500)),
            )
          else if (hasSeries)
            for (final MapEntry<String, List<Map<String, dynamic>>> g
                in groups.entries) ...<Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: _kNavy.withValues(alpha: 0.04),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        g.key == 'NON PRECISEE'
                            ? 'Série non précisée'
                            : 'Série ${g.key}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kNavy),
                      ),
                    ),
                    Text(
                      '${g.value.length} candidat${g.value.length > 1 ? 's' : ''}',
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400),
                    ),
                  ],
                ),
              ),
              for (final Map<String, dynamic> st in g.value)
                _studentRow(st),
            ]
          else
            for (final Map<String, dynamic> st in students) _studentRow(st),
        ],
      ),
    );
  }

  // ── Rendu principal ───────────────────────────────────────────────────────

  Widget _examRow(FederisExam exam) {
    final bool isListsOpen = _listsExamId == exam.id;
    return _FedCard(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _examRowTitle(exam),
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: _kNavy),
                    ),
                    Text(
                      '${exam.examType.toUpperCase()}'
                      '${exam.session != null && exam.session!.isNotEmpty ? '  ·  ${exam.session}' : ''}',
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_kLevelLabels[exam.examType] ?? exam.examType}'
                      '  ·  ${_fedDateFr(exam.startDate)} → ${_fedDateFr(exam.endDate)}',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF475569)),
                    ),
                  ],
                ),
              ),
              _FedStatusChip(exam.status),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              _statBlock('${exam.centersCount}', 'Centres'),
              const SizedBox(width: 10),
              _statBlock('${exam.candidatesCount}', 'Candidats'),
              const SizedBox(width: 10),
              _statBlock('${exam.subjectsCount}', 'Matières'),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (_canOrganize) ...<Widget>[
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: exam.status,
                    isExpanded: true,
                    onChanged: (String? v) {
                      if (v != null) _changeStatus(exam, v);
                    },
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _kNavy),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                            color: _kNavy.withValues(alpha: 0.5)),
                      ),
                    ),
                    items: <String>[
                      ..._kExamStatusLabels.keys,
                      if (!_kExamStatusLabels.containsKey(exam.status))
                        exam.status,
                    ]
                        .map((String s) => DropdownMenuItem<String>(
                              value: s,
                              child: Text(_examStatusLabel(s)),
                            ))
                        .toList(),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              _FedOutlineButton(
                label: isListsOpen
                    ? 'Fermer les listes'
                    : 'Listes écoles',
                icon: Icons.school_outlined,
                onPressed: () => isListsOpen
                    ? _closeSchoolLists()
                    : _openSchoolLists(exam.id),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statBlock(String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F9FC),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _kNavy)),
            Text(label.toUpperCase(),
                style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: _kSlate400,
                    letterSpacing: 0.4)),
          ],
        ),
      ),
    );
  }

  Widget _createform() {
    if (!_showCreate || !_canOrganize) return const SizedBox.shrink();
    return _FedCard(
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const _FedSectionTitle('Nouvel examen'),
          if (_formError != null) ...<Widget>[
            const SizedBox(height: 10),
            _FedBanner(text: _formError!, error: true),
          ],
          const SizedBox(height: 12),
          _FedField(label: 'Code', controller: _codeCtrl, hint: 'CEP-2027'),
          const SizedBox(height: 12),
          _FedField(
              label: 'Nom', controller: _nameCtrl, hint: 'CEP Patronal 2027'),
          const SizedBox(height: 12),
          _FedDropdown(
            label: 'Classe / examen',
            value: _level ?? 'CM2',
            items: _kLevelOptions.entries
                .map((MapEntry<String, String> e) => (e.key, e.value))
                .toList(),
            onChanged: (String? v) => setState(() => _level = v),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _FedDateField(
                  label: 'Début',
                  value: _startDate,
                  onChanged: (String? v) => setState(() => _startDate = v),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FedDateField(
                  label: 'Fin',
                  value: _endDate,
                  onChanged: (String? v) => setState(() => _endDate = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: _FedButton(
              label: 'Créer',
              gold: true,
              busy: _creating,
              onPressed: _createExam,
            ),
          ),
        ],
      ),
    );
  }

  Widget _listsSection() {
    final FederisExam? listsExam = _exams
        .where((FederisExam e) => e.id == _listsExamId)
        .cast<FederisExam?>()
        .firstOrNull;
    final List<Map<String, dynamic>> schools =
        listOf(_schoolLists?['schools']);
    final int totalSchools = iOf(_schoolLists?['totalSchools']);
    final int totalCandidates = iOf(_schoolLists?['totalCandidates']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _FedCard(
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'LISTES OFFICIELLES DES ÉCOLES',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kNavy),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      listsExam != null
                          ? '${listsExam.examType.toUpperCase()} · ${_kLevelLabels[listsExam.examType] ?? listsExam.examType}'
                          : 'Chargement de la campagne…',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Candidats présentés officiellement par les écoles rattachées (adhésion acceptée) — transmis depuis le module Examen de chaque établissement Academia Helm.',
                      style: TextStyle(
                          fontSize: 10.5, color: Color(0xFF94A3B8)),
                    ),
                  ],
                ),
              ),
              Column(
                children: <Widget>[
                  Text('$totalSchools',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _kNavy)),
                  const Text('ÉCOLES',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400)),
                  const SizedBox(height: 6),
                  Text('$totalCandidates',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _kNavy)),
                  const Text('CANDIDATS',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_listsError != null) ...<Widget>[
          _FedBanner(text: _listsError!, error: true),
          const SizedBox(height: 12),
        ],
        if (_listsLoading)
          const _FedLoading(label: 'Chargement des listes officielles…')
        else if (schools.isEmpty)
          _FedEmpty(
            icon: Icons.school_outlined,
            message: 'Aucune liste transmise pour cette campagne',
            sub: 'Les écoles rattachées remplissent leur liste officielle dans '
                'leur module Examen (sous-onglet correspondant à cet examen), '
                'puis la transmettent. Elle apparaîtra ici automatiquement.',
          )
        else
          for (final Map<String, dynamic> school in schools)
            _schoolCard(school),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module examens'),
        PatronatSectionHeader(
          title: 'Examens nationaux',
          subtitle: 'Gérez vos campagnes d\'examens inter-écoles',
          trailing: _canOrganize
              ? _FedButton(
                  label: _showCreate ? 'Fermer' : 'Créer un examen',
                  gold: true,
                  icon: _showCreate ? Icons.close : Icons.add,
                  onPressed: () =>
                      setState(() => _showCreate = !_showCreate),
                )
              : null,
        ),
        if (_showCreate) ...<Widget>[
          _createform(),
          const SizedBox(height: 8),
        ],
        // ── Sous-onglets : Toutes / CEP / BEPC / Baccalauréat / CAP ─────────
        _FedCard(
          padding: const EdgeInsets.all(6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final (String, String) tab in <(String, String)>[
                  ('ALL', 'Toutes'),
                  ('CEP', 'CEP'),
                  ('BEPC', 'BEPC'),
                  ('BAC', 'Baccalauréat'),
                  ('CAP', 'CAP'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setState(() => _activeTab = tab.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: _activeTab == tab.$1
                              ? Colors.white
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: _activeTab == tab.$1
                              ? <BoxShadow>[
                                  BoxShadow(
                                    color: Colors.black
                                        .withValues(alpha: 0.06),
                                    blurRadius: 4,
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          children: <Widget>[
                            Text(
                              tab.$2,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: _activeTab == tab.$1
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: _activeTab == tab.$1
                                    ? _kNavy
                                    : _kSlate500,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: _activeTab == tab.$1
                                    ? _kNavy
                                    : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${_tabCount(tab.$1)}',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: _activeTab == tab.$1
                                      ? Colors.white
                                      : _kSlate600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // ── Liste des examens ───────────────────────────────────────────────
        if (_loading)
          const _FedLoading()
        else if (_filteredExams.isEmpty)
          _FedEmpty(
            icon: Icons.assignment_outlined,
            message: _activeTab == 'ALL'
                ? 'Aucun examen pour l\'année scolaire active.'
                : 'Aucune campagne ${_examTypeLabel(_activeTab)} pour l\'année scolaire active.',
            sub: _canOrganize ? 'Créez votre première campagne.' : null,
          )
        else
          for (final FederisExam exam in _filteredExams) _examRow(exam),
        // ── Listes officielles de la campagne sélectionnée ─────────────────
        if (_listsExamId != null) ...<Widget>[
          const SizedBox(height: 14),
          _listsSection(),
        ],
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 3. CENTRES, SALLES & SURVEILLANTS — replica FederisCentersPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatCentersSection extends ConsumerStatefulWidget {
  const PatronatCentersSection({super.key});

  @override
  ConsumerState<PatronatCentersSection> createState() =>
      _PatronatCentersSectionState();
}

class _PatronatCentersSectionState
    extends ConsumerState<PatronatCentersSection> {
  PatronatRepository? _repo;
  List<FederisExam> _exams = const <FederisExam>[];
  String? _examId;
  List<FederisCenter> _centers = const <FederisCenter>[];
  bool _examsLoading = true;
  bool _loading = false;
  bool _busy = false;
  String _tab = 'centres'; // 'centres' | 'surveillants'
  String? _roomTargetId;

  final TextEditingController _cCode = TextEditingController();
  final TextEditingController _cName = TextEditingController();
  final TextEditingController _cAddress = TextEditingController();
  final TextEditingController _cContact = TextEditingController();
  final TextEditingController _cPhone = TextEditingController();

  final TextEditingController _rCode = TextEditingController();
  final TextEditingController _rName = TextEditingController();
  final TextEditingController _rCapacity = TextEditingController();
  final TextEditingController _rBuilding = TextEditingController();
  final TextEditingController _rFloor = TextEditingController();

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canOrganize => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  FederisExam? get _currentExam => _exams
      .where((FederisExam e) => e.id == _examId)
      .cast<FederisExam?>()
      .firstOrNull;

  int get _totalRooms => _centers.fold<int>(
      0, (int sum, FederisCenter c) => sum + c.rooms.length);

  int get _totalCapacity => _centers.fold<int>(
      0,
      (int sum, FederisCenter c) =>
          sum + c.rooms.fold<int>(0, (int s, FederisRoom r) => s + r.capacity));

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[
      _cCode, _cName, _cAddress, _cContact, _cPhone,
      _rCode, _rName, _rCapacity, _rBuilding, _rFloor,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _init() async {
    setState(() => _examsLoading = true);
    final List<FederisExam> exams = await repo.exams();
    if (!mounted) return;
    setState(() {
      _exams = exams;
      _examId = exams.isNotEmpty ? exams.first.id : null;
      _examsLoading = false;
    });
    await _loadCenters();
  }

  Future<void> _loadCenters() async {
    if (_examId == null) {
      setState(() => _centers = const <FederisCenter>[]);
      return;
    }
    setState(() => _loading = true);
    final List<FederisCenter> centers = await repo.centers(_examId!);
    if (!mounted) return;
    setState(() {
      _centers = centers;
      _loading = false;
    });
  }

  void _resetCenterForm() {
    _cCode.clear();
    _cName.clear();
    _cAddress.clear();
    _cContact.clear();
    _cPhone.clear();
  }

  void _resetRoomForm() {
    _rCode.clear();
    _rName.clear();
    _rCapacity.clear();
    _rBuilding.clear();
    _rFloor.clear();
  }

  // ── Exports (liste officielle des centres et salles) ──────────────────────

  String get _examFileTag => _currentExam?.examType ?? 'examen';

  Future<void> _exportList(String kind) async {
    if (_examId == null) return;
    if (kind == 'excel') {
      await ExportService.runWithLoader(
        context,
        'Génération du classeur Excel des centres…',
        'Classeur Excel des centres et salles généré.',
        () async {
          final Uint8List? bytes = await repo.excelExport(_examId!, 'centres');
          if (bytes == null || bytes.isEmpty) return false;
          return ExportService.shareBytes(
            bytes: bytes,
            fileName: 'Liste_Centres_Salles_$_examFileTag.xlsx',
            text: 'Liste officielle des centres et salles — Academia Federis.',
          );
        },
      );
    } else {
      await ExportService.runWithLoader(
        context,
        'Génération de la liste PDF des centres…',
        'Liste des centres et salles PDF générée.',
        () => ExportService.downloadAndShare(
          context,
          ref,
          client: ref.read(apiClientProvider),
          method: 'GET',
          path: '/federis/exams/$_examId/pdf/centres',
          fallbackFileName: 'Liste_Centres_Salles_$_examFileTag.pdf',
          shareText:
              'Liste officielle des centres et salles — Academia Federis.',
        ),
      );
    }
  }

  Future<void> _exportSurveillantsExcel() async {
    if (_examId == null) return;
    await ExportService.runWithLoader(
      context,
      'Génération du classeur Excel des surveillants…',
      'Classeur Excel des surveillants généré.',
      () async {
        final Uint8List? bytes =
            await repo.excelExport(_examId!, 'surveillants');
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: 'Liste_Surveillants_$_examFileTag.xlsx',
          text: 'Liste officielle des surveillants — Academia Federis.',
        );
      },
    );
  }

  // ── CRUD centres / salles ─────────────────────────────────────────────────

  Future<bool> _createCenter() async {
    if (_examId == null) return false;
    final String code = _cCode.text.trim();
    final String name = _cName.text.trim();
    if (code.isEmpty || name.isEmpty) {
      _toast('Code et établissement d\'accueil sont obligatoires.',
          error: true);
      return false;
    }
    setState(() => _busy = true);
    try {
      await repo.createCenter(_examId!, <String, dynamic>{
        'code': code,
        'name': name,
        'address': _cAddress.text.trim(),
        'contactName': _cContact.text.trim(),
        'contactPhone': _cPhone.text.trim(),
      });
      _resetCenterForm();
      _toast('Centre ${code.toUpperCase()} créé.');
      await _loadCenters();
      if (mounted) setState(() => _busy = false);
      return true;
    } catch (e) {
      _toast(_fedErrMsg(e, 'Création impossible.'), error: true);
    }
    if (mounted) setState(() => _busy = false);
    return false;
  }

  Future<void> _archiveCenter(FederisCenter center) async {
    final bool ok = await _fedConfirm(
      context,
      title: 'Archiver le centre',
      message: 'Archiver « ${center.name} » ? Le centre sera retiré de la '
          'liste active de cet examen.',
      confirmLabel: 'Archiver',
    );
    if (!ok) return;
    try {
      await repo.updateCenter(center.id, <String, dynamic>{
        'status': 'ARCHIVED',
      });
      _toast('Centre ${center.name} archivé.');
      await _loadCenters();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Archivage impossible.'), error: true);
    }
  }

  Future<void> _createRoom(FederisCenter center) async {
    final String code = _rCode.text.trim();
    final num? capacity = num.tryParse(_rCapacity.text.trim());
    if (code.isEmpty || capacity == null || capacity <= 0) {
      _toast('Code et capacité (> 0) sont obligatoires.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await repo.createRoom(center.id, <String, dynamic>{
        'code': code,
        if (_rName.text.trim().isNotEmpty) 'name': _rName.text.trim(),
        'capacity': capacity.toInt(),
        if (_rBuilding.text.trim().isNotEmpty)
          'building': _rBuilding.text.trim(),
        if (_rFloor.text.trim().isNotEmpty)
          'floor': int.tryParse(_rFloor.text.trim()),
      }..removeWhere((String k, dynamic v) => v == null));
      _resetRoomForm();
      setState(() => _roomTargetId = null);
      _toast('Salle ${code.toUpperCase()} ajoutée.');
      await _loadCenters();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Création impossible.'), error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _editRoom(FederisRoom room) async {
    final TextEditingController name =
        TextEditingController(text: room.name);
    final TextEditingController capacity =
        TextEditingController(text: '${room.capacity}');
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext bctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Modifier la salle',
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: _kNavy)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _FedField(label: 'Nom', controller: name, hint: 'Salle 12A'),
            const SizedBox(height: 12),
            _FedField(
              label: 'Capacité',
              controller: capacity,
              hint: '40',
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(bctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(bctx).pop(true),
            child: const Text('Enregistrer',
                style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final num? cap = num.tryParse(capacity.text.trim());
    if (cap == null || cap <= 0) {
      _toast('Capacité invalide.', error: true);
      return;
    }
    try {
      await repo.updateRoom(room.id, <String, dynamic>{
        'name': name.text.trim(),
        'capacity': cap.toInt(),
      });
      _toast('Salle mise à jour.');
      await _loadCenters();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Modification impossible.'), error: true);
    }
  }

  Future<void> _openCenterForm() async {
    _resetCenterForm();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext sctx, void Function(void Function()) setS) =>
            Padding(
          padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(sctx).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const _FedSectionTitle(
                  'Nouveau centre d\'accueil',
                  subtitle:
                      'Un examen peut mobiliser PLUSIEURS centres — ajoutez-en '
                      'autant que les besoins du terrain l\'exigent.',
                ),
                const SizedBox(height: 14),
                _FedField(
                    label: 'Code',
                    controller: _cCode,
                    hint: 'CTR-COTONOU'),
                const SizedBox(height: 12),
                _FedField(
                    label: 'Établissement d\'accueil',
                    controller: _cName,
                    hint: 'Lycée Coulibaly'),
                const SizedBox(height: 12),
                _FedField(
                    label: 'Adresse',
                    controller: _cAddress,
                    hint: 'Cotonou, quartier…'),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: _FedField(
                          label: 'Contact',
                          controller: _cContact,
                          hint: 'Chef de centre'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _FedField(
                          label: 'Téléphone',
                          controller: _cPhone,
                          hint: '01 …'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Center(
                  child: _FedButton(
                    label: 'Créer le centre',
                    gold: true,
                    busy: _busy,
                    onPressed: () async {
                      final bool ok = await _createCenter();
                      if (ok && sctx.mounted) Navigator.of(sctx).pop();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _roomCard(FederisRoom room) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDBEAFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  room.name.isEmpty ? 'Salle' : room.name,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy),
                ),
              ),
              InkWell(
                onTap: () => _editRoom(room),
                child: const Icon(Icons.edit_outlined,
                    size: 15, color: _kSlate500),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('Capacité : ${room.capacity} places',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _kSlate500)),
        ],
      ),
    );
  }

  Widget _centerCard(FederisCenter center) {
    final int roomsCapacity =
        center.rooms.fold<int>(0, (int s, FederisRoom r) => s + r.capacity);
    return _FedCard(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFEFF6FF))),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    center.code.length >= 2
                        ? center.code.substring(0, 2)
                        : center.code,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E40AF)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(center.name,
                                style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy)),
                          ),
                          _FedChip(center.code),
                        ],
                      ),
                      Text(
                        '${(center.address ?? '').isEmpty ? 'Adresse non renseignée' : center.address}'
                        '${(center.city ?? '').isNotEmpty ? ' · ${center.city}' : ''}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: _kSlate400),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${center.rooms.length} salle(s) · $roomsCapacity places',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1E3A8A)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (center.rooms.isEmpty)
                  const Text(
                    'Aucune salle — la capacité du centre est nulle tant qu\'aucune salle n\'est créée.',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _kSlate400),
                  )
                else
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.6,
                    children: center.rooms
                        .map((FederisRoom r) => _roomCard(r))
                        .toList(),
                  ),
                if (_canOrganize) ...<Widget>[
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _FedOutlineButton(
                          label: '+ Salle',
                          icon: Icons.add,
                          onPressed: () {
                            _resetRoomForm();
                            setState(() {
                              _roomTargetId = _roomTargetId == center.id
                                  ? null
                                  : center.id;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _FedOutlineButton(
                          label: 'Archiver',
                          icon: Icons.archive_outlined,
                          color: _kSlate500,
                          onPressed: () => _archiveCenter(center),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_roomTargetId == center.id && _canOrganize) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F9FC),
                      borderRadius: BorderRadius.circular(12),
                      border:
                          Border.all(color: const Color(0xFFDBEAFE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: _FedField(
                                  label: 'Code',
                                  controller: _rCode,
                                  hint: 'S-01'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _FedField(
                                  label: 'Nom',
                                  controller: _rName,
                                  hint: 'Salle 12A'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _FedField(
                                  label: 'Capacité',
                                  controller: _rCapacity,
                                  hint: '40',
                                  keyboardType: TextInputType.number),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: _FedField(
                                  label: 'Bâtiment',
                                  controller: _rBuilding,
                                  hint: 'Bloc A'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _FedField(
                                  label: 'Étage',
                                  controller: _rFloor,
                                  hint: '1',
                                  keyboardType: TextInputType.number),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: _FedButton(
                            label: 'Ajouter',
                            gold: true,
                            busy: _busy,
                            onPressed: () => _createRoom(center),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _surveillantsTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _FedSectionTitle(
                'Gestion des surveillants / Correction',
                subtitle:
                    'Demande aux écoles rattachées, listes d\'enseignants reçues '
                    'par école + récapitulatif global, répartition par centre et '
                    'par salle, notifications aux enseignants.',
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: const Text(
                  'Ce sous-module web s\'appuie sur les endpoints '
                  '/federis/supervisors* (demandes, listes reçues, affectations, '
                  'comptes surveillants), non encore exposés par le repository '
                  'mobile : il est donc consultable sur le portail web. '
                  'L\'export Excel des surveillants reste disponible ci-dessous.',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF92400E)),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: _FedOutlineButton(
                  label: 'Excel surveillants',
                  icon: Icons.table_view,
                  onPressed:
                      _examId == null ? null : _exportSurveillantsExcel,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module logistique'),
        PatronatSectionHeader(
          title: 'Centres, salles & Surveillants',
          subtitle:
              'Organisez le réseau des centres d\'accueil et leurs salles, et '
              'gérez les surveillants : demande aux écoles rattachées, répartition '
              'par centre et par salle, notifications aux enseignants.',
          trailing: _canOrganize && _tab == 'centres'
              ? _FedButton(
                  label: 'Ajouter un centre',
                  gold: true,
                  icon: Icons.add,
                  onPressed: _examId == null ? null : _openCenterForm,
                )
              : null,
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: PatronatKpiCard(
                  label: 'Centres',
                  value: '${_centers.length}',
                  icon: Icons.location_city_outlined),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PatronatKpiCard(
                  label: 'Salles',
                  value: '$_totalRooms',
                  icon: Icons.meeting_room_outlined),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PatronatKpiCard(
                  label: 'Places',
                  value: '$_totalCapacity',
                  icon: Icons.event_seat_outlined),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // ── Onglets du module ────────────────────────────────────────────────
        _FedCard(
          padding: const EdgeInsets.all(6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _moduleTab('centres', 'Centres et salles'),
              ),
              Expanded(
                child: _moduleTab(
                    'surveillants', 'Gestion des surveillants / Correction'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Sélecteur d'examen partagé ───────────────────────────────────────
        _FedExamPicker(
          exams: _exams,
          value: _examId,
          loading: _examsLoading,
          onChanged: (String? v) {
            setState(() => _examId = v);
            _loadCenters();
          },
        ),
        const SizedBox(height: 10),
        if (_tab == 'centres' && _examId != null)
          Row(
            children: <Widget>[
              const Text('EXPORTER',
                  style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate400)),
              const SizedBox(width: 10),
              _FedOutlineButton(
                label: 'Liste PDF',
                icon: Icons.picture_as_pdf_outlined,
                onPressed: _centers.isEmpty ? null : () => _exportList('pdf'),
              ),
              const SizedBox(width: 8),
              _FedOutlineButton(
                label: 'Liste Excel',
                icon: Icons.table_view,
                onPressed:
                    _centers.isEmpty ? null : () => _exportList('excel'),
              ),
            ],
          ),
        const SizedBox(height: 12),
        if (_tab == 'centres') ...<Widget>[
          if (_loading)
            const _FedLoading(label: 'Chargement des centres…')
          else if (_examId == null)
            const _FedEmpty(
              icon: Icons.location_city_outlined,
              message: 'Aucun examen — créez d\'abord une campagne.',
            )
          else if (_centers.isEmpty)
            _FedEmpty(
              icon: Icons.location_city_outlined,
              message: 'Aucun centre pour cet examen.',
              sub: _canOrganize
                  ? 'Ajoutez le premier centre d\'accueil avec « Ajouter un centre ».'
                  : null,
            )
          else
            for (final FederisCenter center in _centers)
              _centerCard(center),
        ] else
          _surveillantsTab(),
      ],
    );
  }

  Widget _moduleTab(String id, String label) {
    final bool active = _tab == id;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _tab = id),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: active
              ? <BoxShadow>[
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? _kNavy : _kSlate500,
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 4. CANDIDATS — replica FederisCandidatesPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatCandidatesSection extends ConsumerStatefulWidget {
  const PatronatCandidatesSection({super.key});

  @override
  ConsumerState<PatronatCandidatesSection> createState() =>
      _PatronatCandidatesSectionState();
}

class _PatronatCandidatesSectionState
    extends ConsumerState<PatronatCandidatesSection> {
  PatronatRepository? _repo;
  List<FederisExam> _exams = const <FederisExam>[];
  String? _examId;
  List<FederisCandidate> _candidates = const <FederisCandidate>[];
  List<FederisCenter> _centers = const <FederisCenter>[];
  bool _examsLoading = true;
  bool _loading = false;
  bool _working = false;
  bool _assigningCenter = false;
  bool _confirmTables = false;
  String _search = '';
  Timer? _debounce;
  final Set<String> _selectedIds = <String>{};
  String? _targetCenterId;

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canManageCandidates =>
      canWritePatronat(_role, 'candidates');

  bool get _canOrganize => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  FederisExam? get _selectedExam => _exams
      .where((FederisExam e) => e.id == _examId)
      .cast<FederisExam?>()
      .firstOrNull;

  String? get _activeType => _selectedExam?.examType;

  List<FederisExam> get _activeTypeExams => _activeType == null
      ? const <FederisExam>[]
      : _exams.where((FederisExam e) => e.examType == _activeType).toList();

  int get _total => _candidates.length;

  int get _withoutCenter => _candidates
      .where((FederisCandidate c) => (c.centerName ?? '').isEmpty)
      .length;

  int get _withoutTable => _candidates
      .where((FederisCandidate c) => (c.tableNumber ?? '').isEmpty)
      .length;

  int get _placesInRooms => _centers.fold<int>(
      0,
      (int sum, FederisCenter c) =>
          sum + c.rooms.fold<int>(0, (int s, FederisRoom r) => s + r.capacity));

  Map<String, int> get _typeCounts {
    final Map<String, int> counts = <String, int>{};
    for (final FederisExam e in _exams) {
      counts[e.examType] =
          (counts[e.examType] ?? 0) + e.candidatesCount;
    }
    return counts;
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _init() async {
    setState(() => _examsLoading = true);
    final List<FederisExam> exams = await repo.exams();
    if (!mounted) return;
    setState(() {
      _exams = exams;
      _examId = exams.isNotEmpty ? exams.first.id : null;
      _examsLoading = false;
    });
    await Future.wait(<Future<dynamic>>[_loadCandidates(), _loadCenters()]);
  }

  Future<void> _loadCandidates() async {
    if (_examId == null) {
      setState(() => _candidates = const <FederisCandidate>[]);
      return;
    }
    setState(() => _loading = true);
    final List<FederisCandidate> list =
        await repo.candidates(_examId!, search: _search);
    if (!mounted) return;
    setState(() {
      _candidates = list;
      _loading = false;
    });
  }

  Future<void> _loadCenters() async {
    if (_examId == null) {
      setState(() => _centers = const <FederisCenter>[]);
      return;
    }
    final List<FederisCenter> centers = await repo.centers(_examId!);
    if (!mounted) return;
    setState(() => _centers = centers);
  }

  void _onSearchChanged(String v) {
    _search = v;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _loadCandidates();
    });
  }

  void _switchType(String type) {
    final List<FederisExam> ofType =
        _exams.where((FederisExam e) => e.examType == type).toList();
    if (ofType.isEmpty) return;
    setState(() {
      _examId = ofType.first.id;
      _selectedIds.clear();
      _targetCenterId = null;
      _confirmTables = false;
    });
    Future.wait(<Future<dynamic>>[_loadCandidates(), _loadCenters()]);
  }

  // ── Ajout manuel d'un candidat ────────────────────────────────────────────

  Future<void> _openCandidateForm() async {
    if (_examId == null) return;
    final TextEditingController firstName = TextEditingController();
    final TextEditingController lastName = TextEditingController();
    final TextEditingController birth = TextEditingController();
    final TextEditingController school = TextEditingController();
    final TextEditingController matricule = TextEditingController();
    final TextEditingController place = TextEditingController();
    final TextEditingController phone = TextEditingController();
    final TextEditingController email = TextEditingController();
    String gender = '';
    String? formError;
    bool working = false;
    await showDialog<void>(
      context: context,
      builder: (BuildContext bctx) => StatefulBuilder(
        builder: (BuildContext dctx, void Function(void Function()) setD) {
          Future<void> submit() async {
            if (firstName.text.trim().isEmpty ||
                lastName.text.trim().isEmpty) {
              setD(() => formError = 'Prénom et nom sont obligatoires.');
              return;
            }
            setD(() {
              working = true;
              formError = null;
            });
            try {
              await repo.createCandidate(_examId!, <String, dynamic>{
                'firstName': firstName.text.trim(),
                'lastName': lastName.text.trim(),
                if (birth.text.trim().isNotEmpty)
                  'dateOfBirth': birth.text.trim(),
                if (gender.isNotEmpty) 'gender': gender,
                if (school.text.trim().isNotEmpty)
                  'schoolName': school.text.trim(),
                if (matricule.text.trim().isNotEmpty)
                  'matricule': matricule.text.trim(),
                if (place.text.trim().isNotEmpty)
                  'placeOfBirth': place.text.trim(),
                if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim(),
                if (email.text.trim().isNotEmpty) 'email': email.text.trim(),
              }..removeWhere((String k, dynamic v) => v == null));
              if (dctx.mounted) Navigator.of(dctx).pop();
              _toast('Candidat ajouté.');
              await Future.wait(
                  <Future<dynamic>>[_loadCandidates(), _loadCenters()]);
            } catch (e) {
              setD(() {
                working = false;
                formError = _fedErrMsg(e, 'Ajout impossible.');
              });
            }
          }

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Ajouter un candidat',
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _kNavy)),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (formError != null) ...<Widget>[
                      _FedBanner(text: formError!, error: true),
                      const SizedBox(height: 10),
                    ],
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _FedField(
                              label: 'Prénom *',
                              controller: firstName,
                              hint: 'Prénom'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _FedField(
                              label: 'Nom *',
                              controller: lastName,
                              hint: 'Nom'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: _FedDateField(
                            label: 'Date de naissance',
                            value: birth.text,
                            onChanged: (String? v) => setD(() =>
                                birth.text = v ?? ''),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _FedDropdown(
                            label: 'Sexe',
                            value: gender,
                            items: <(String, String)>[
                              ('', '—'),
                              ('M', 'M'),
                              ('F', 'F'),
                            ],
                            onChanged: (String? v) =>
                                setD(() => gender = v ?? ''),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _FedField(
                        label: 'École',
                        controller: school,
                        hint: 'École de provenance'),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _FedField(
                              label: 'Matricule',
                              controller: matricule,
                              hint: 'Généré si vide'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _FedField(
                              label: 'Lieu de naissance',
                              controller: place,
                              hint: 'Lieu de naissance'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _FedField(
                              label: 'Téléphone',
                              controller: phone,
                              hint: 'Téléphone'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _FedField(
                              label: 'Email',
                              controller: email,
                              hint: 'Email'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dctx).pop(),
                child: const Text('Annuler'),
              ),
              _FedButton(
                label: 'Ajouter',
                gold: true,
                busy: working,
                onPressed: submit,
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  Future<void> _generateAnonymats() async {
    if (_examId == null) return;
    setState(() => _working = true);
    try {
      await repo.generateAnonymats(_examId!);
      _toast('Anonymats générés.');
      await _loadCandidates();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Génération impossible.'), error: true);
    }
    if (mounted) setState(() => _working = false);
  }

  Future<void> _applyCenter(String? centerId) async {
    if (_examId == null || _selectedIds.isEmpty) return;
    if (centerId == null) {
      final int withCenter = _candidates
          .where((FederisCandidate c) =>
              _selectedIds.contains(c.id) &&
              (c.centerName ?? '').isNotEmpty)
          .length;
      if (withCenter > 0) {
        final bool ok = await _fedConfirm(
          context,
          title: 'Retirer du centre',
          message: 'Retirer $withCenter candidat(s) de leur centre d\'examen ? '
              'Leurs salles et numéros de table seront réinitialisés.',
          confirmLabel: 'Retirer',
        );
        if (!ok) return;
      }
    }
    setState(() => _assigningCenter = true);
    try {
      await repo.assignCandidateCenter(_examId!, <String, dynamic>{
        'candidateIds': _selectedIds.toList(),
        'centerId': centerId,
      });
      _toast(centerId == null
          ? 'Candidats retirés de leur centre.'
          : 'Affectation enregistrée.');
      setState(() {
        _selectedIds.clear();
        _targetCenterId = null;
      });
      await Future.wait(<Future<dynamic>>[_loadCandidates(), _loadCenters()]);
    } catch (e) {
      _toast(_fedErrMsg(e, 'Affectation impossible.'), error: true);
    }
    if (mounted) setState(() => _assigningCenter = false);
  }

  Future<void> _purgeDuplicates() async {
    if (_examId == null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Purger les doublons',
      message: 'Supprimer les lignes en double ? Pour chaque personne, une '
          'seule inscription est conservée (la plus complète).',
    );
    if (!ok) return;
    setState(() => _working = true);
    try {
      await repo.purgeDuplicateCandidates(_examId!);
      _toast('Doublons purgés.');
      await Future.wait(<Future<dynamic>>[_loadCandidates(), _loadCenters()]);
    } catch (e) {
      _toast(_fedErrMsg(e, 'Purge impossible.'), error: true);
    }
    if (mounted) setState(() => _working = false);
  }

  Future<void> _runAssignTables() async {
    if (_examId == null) return;
    setState(() => _confirmTables = false);
    setState(() => _working = true);
    try {
      await repo.assignTables(_examId!);
      _toast('Affectation terminée.');
      await Future.wait(<Future<dynamic>>[_loadCandidates(), _loadCenters()]);
    } catch (e) {
      _toast(_fedErrMsg(e, 'Affectation impossible.'), error: true);
    }
    if (mounted) setState(() => _working = false);
  }

  // ── Exports ───────────────────────────────────────────────────────────────

  String get _examFileTag => _selectedExam?.examType ?? 'examen';

  Future<void> _exportPdfCandidats() async {
    if (_examId == null) return;
    await ExportService.runWithLoader(
      context,
      'Génération de la liste officielle PDF…',
      'Liste officielle PDF générée.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/federis/exams/$_examId/pdf/candidats',
        fallbackFileName: 'Liste_Officielle_Candidats_$_examFileTag.pdf',
        shareText: 'Liste officielle des candidats — Academia Federis.',
      ),
    );
  }

  Future<void> _exportExcel(String kind) async {
    if (_examId == null) return;
    final String fileName;
    switch (kind) {
      case 'centres':
        fileName = 'Liste_Centres_Salles_$_examFileTag.xlsx';
        break;
      case 'surveillants':
        fileName = 'Liste_Surveillants_$_examFileTag.xlsx';
        break;
      default:
        fileName = 'Liste_Candidats_$_examFileTag.xlsx';
    }
    await ExportService.runWithLoader(
      context,
      'Génération du classeur Excel…',
      'Classeur Excel généré.',
      () async {
        final Uint8List? bytes = await repo.excelExport(_examId!, kind);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: fileName,
          text: 'Liste officielle — Academia Federis.',
        );
      },
    );
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _candidateRow(FederisCandidate c) {
    final bool isSelected = _selectedIds.contains(c.id);
    final String initial = (c.fullName.isNotEmpty ? c.fullName[0] : '?')
        .toUpperCase();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isSelected
            ? const Color(0xFFEFF6FF).withValues(alpha: 0.6)
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_canOrganize)
            Checkbox(
              value: isSelected,
              visualDensity: VisualDensity.compact,
              activeColor: _kNavy,
              onChanged: (bool? v) => setState(() {
                if (v == true) {
                  _selectedIds.add(c.id);
                } else {
                  _selectedIds.remove(c.id);
                }
              }),
            ),
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(initial,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kNavy)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  c.fullName,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _kNavy),
                ),
                const SizedBox(height: 2),
                Text(
                  'Mat. ${c.matricule ?? '—'}'
                  '${(c.birthDate ?? '').isNotEmpty ? '  ·  Né(e) le ${_fedDateFr(c.birthDate)}' : ''}',
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 2),
                Text(
                  'École : ${c.schoolName ?? '—'}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _kNavy),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    _FedChip(
                      (c.centerName ?? '').isEmpty
                          ? 'Non affecté'
                          : c.centerName!,
                      bg: (c.centerName ?? '').isEmpty
                          ? const Color(0xFFF1F5F9)
                          : const Color(0xFFEFF6FF),
                      fg: (c.centerName ?? '').isEmpty
                          ? _kSlate500
                          : const Color(0xFF1E40AF),
                    ),
                    if ((c.roomName ?? '').isNotEmpty)
                      _FedChip('Salle ${c.roomName}',
                          bg: const Color(0xFFF7F9FC), fg: _kSlate600),
                    if ((c.tableNumber ?? '').isNotEmpty)
                      _FedChip('Table ${c.tableNumber}',
                          bg: _kNavy, fg: Colors.white),
                    if ((c.status ?? '').isNotEmpty)
                      _FedChip(
                        _candidateStatusLabel(c.status),
                        bg: _candidateStatusColors(c.status).$1,
                        fg: _candidateStatusColors(c.status).$2,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _phase1Card() {
    if (!_canOrganize || _examId == null) return const SizedBox.shrink();
    return _FedCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              Text(
                'ÉTAPE 1 — AFFECTATION DES CANDIDATS AUX CENTRES',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: _kNavy),
              ),
              Text(
                '(le n° de table ne peut être généré qu\'après cette étape)',
                style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: _kSlate400),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_selectedIds.isEmpty)
            const Text(
              'Cochez les candidats dans le registre ci-dessous (ou « tout sélectionner »), puis '
              'attribuez-leur un centre d\'accueil : chaque candidat est orienté vers UN seul '
              'centre, au choix du patronat. Les numéros de table — format {salle}-{n°} (ex. S01-001) — '
              'seront générés à l\'étape 2 dans les salles de leur centre.',
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569)),
            )
          else ...<Widget>[
            Text(
              '${_selectedIds.length} candidat(s) sélectionné(s)',
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kNavy),
            ),
            const SizedBox(height: 8),
            _FedDropdown(
              label: 'Centre d\'accueil',
              value: _targetCenterId ?? '',
              items: <(String, String)>[
                (
                  '',
                  _centers.isEmpty
                      ? 'Aucun centre disponible'
                      : '— Choisir le centre d\'accueil —'
                ),
                for (final FederisCenter c in _centers)
                  (
                    c.id,
                    '${c.code} — ${c.name} (${c.rooms.length} salle(s) · '
                        '${c.rooms.fold<int>(0, (int s, FederisRoom r) => s + r.capacity)} places)'
                  ),
              ],
              onChanged: (String? v) =>
                  setState(() => _targetCenterId = v),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _FedButton(
                  label: 'Affecter au centre',
                  gold: true,
                  busy: _assigningCenter,
                  onPressed: (_targetCenterId == null ||
                          _targetCenterId!.isEmpty)
                      ? null
                      : () => _applyCenter(_targetCenterId),
                ),
                _FedOutlineButton(
                  label: 'Retirer du centre',
                  busy: _assigningCenter,
                  onPressed: () => _applyCenter(null),
                ),
                _FedOutlineButton(
                  label: 'Tout désélectionner',
                  color: _kSlate500,
                  onPressed: () => setState(() => _selectedIds.clear()),
                ),
              ],
            ),
          ],
          if (_centers.isEmpty) ...<Widget>[
            const SizedBox(height: 8),
            const Text(
              'Aucun centre pour cet examen — créez d\'abord vos centres et salles dans « Centres, salles & Surveillants ».',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFB45309)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _phase2Card() {
    if (!_canOrganize || _examId == null || !_confirmTables) {
      return const SizedBox.shrink();
    }
    final int withCenter = _total - _withoutCenter;
    return _FedCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const _FedSectionTitle('Étape 2 — Générer les numéros de table'),
          const SizedBox(height: 8),
          const Text(
            'Chaque candidat déjà affecté à un centre reçoit une salle de composition et un '
            'numéro aligné sur son centre et sa salle : {code salle}-{n°} (ex. S01-001, S01-002…). '
            'Les candidats sans centre ne seront PAS numérotés. La série redémarre dans chaque salle.',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569)),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              _FedMiniStat(
                  label: 'Avec centre',
                  value: '$withCenter',
                  color: _kNavy),
              const SizedBox(width: 8),
              _FedMiniStat(
                  label: 'Sans centre',
                  value: '$_withoutCenter',
                  color: const Color(0xFFB45309)),
              const SizedBox(width: 8),
              _FedMiniStat(
                  label: 'Places en salles',
                  value: '$_placesInRooms',
                  color: _kSlate600),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _FedButton(
                label: 'Confirmer la génération',
                gold: true,
                busy: _working,
                onPressed: withCenter == 0 ? null : _runAssignTables,
              ),
              _FedOutlineButton(
                label: 'Annuler',
                color: _kSlate500,
                onPressed: () =>
                    setState(() => _confirmTables = false),
              ),
            ],
          ),
          if (withCenter == 0) ...<Widget>[
            const SizedBox(height: 8),
            const Text(
              'Aucun candidat n\'est encore affecté à un centre — réalisez d\'abord l\'étape 1.',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFB45309)),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<String> visibleTypes = _kExamTypes
        .map(((String, String) t) => t.$1)
        .where((String t) =>
            _exams.any((FederisExam e) => e.examType == t))
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module candidats'),
        PatronatSectionHeader(
          title: 'Fichier national des candidats',
          subtitle:
              'Registre des candidats par examen — matricules, écoles, centres, '
              'salles et numéros de table.',
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: PatronatKpiCard(
                  label: 'Candidats',
                  value: '$_total',
                  icon: Icons.badge_outlined),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PatronatKpiCard(
                  label: 'Sans centre',
                  value: '$_withoutCenter',
                  icon: Icons.location_off_outlined,
                  color: const Color(0xFFD97706)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PatronatKpiCard(
                  label: 'Sans table',
                  value: '$_withoutTable',
                  icon: Icons.pin_outlined,
                  color: const Color(0xFFB91C1C)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // ── Onglets de catégorisation CEP / BEPC / BAC / CAP ────────────────
        if (_examsLoading)
          const _FedLoading(label: 'Chargement des campagnes…')
        else if (visibleTypes.isEmpty)
          _FedEmpty(
            icon: Icons.assignment_outlined,
            message: 'Aucun examen — créez d\'abord une campagne dans le module Examens.',
          )
        else
          _FedTypeTabs(
            active: _activeType ?? '',
            counts: _typeCounts,
            onSelect: _switchType,
          ),
        const SizedBox(height: 12),
        // ── Sélecteur de campagne + actions ─────────────────────────────────
        if (_examId != null) ...<Widget>[
          _FedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_activeTypeExams.length > 1)
                  _FedDropdown(
                    label: 'Campagne',
                    value: _examId ?? '',
                    items: _activeTypeExams
                        .map((FederisExam e) =>
                            (e.id, _examPickerLabel(e)))
                        .toList(),
                    onChanged: (String? v) {
                      setState(() {
                        _examId = v;
                        _selectedIds.clear();
                        _targetCenterId = null;
                        _confirmTables = false;
                      });
                      Future.wait(<Future<dynamic>>[
                        _loadCandidates(),
                        _loadCenters(),
                      ]);
                    },
                  )
                else
                  Text(
                    'CAMPAGNE  ·  ${_examRowTitle(_selectedExam ?? _exams.first)}',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: _kNavy),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    if (_canManageCandidates) ...<Widget>[
                      _FedButton(
                        label: 'Ajouter un candidat',
                        icon: Icons.person_add_alt_1,
                        onPressed: _openCandidateForm,
                      ),
                      _FedButton(
                        label: 'Générer les anonymats',
                        busy: _working,
                        onPressed: _generateAnonymats,
                      ),
                      _FedOutlineButton(
                        label: 'Purger les doublons',
                        color: const Color(0xFFB45309),
                        busy: _working,
                        onPressed: _purgeDuplicates,
                      ),
                    ],
                    _FedOutlineButton(
                      label: 'Liste PDF',
                      icon: Icons.picture_as_pdf_outlined,
                      onPressed:
                          _total == 0 ? null : _exportPdfCandidats,
                    ),
                    _FedOutlineButton(
                      label: 'Excel candidats',
                      icon: Icons.table_view,
                      onPressed:
                          _total == 0 ? null : () => _exportExcel('candidats'),
                    ),
                    _FedOutlineButton(
                      label: 'Excel centres',
                      icon: Icons.table_view,
                      onPressed:
                          _total == 0 ? null : () => _exportExcel('centres'),
                    ),
                    _FedOutlineButton(
                      label: 'Excel surveillants',
                      icon: Icons.table_view,
                      onPressed: _total == 0
                          ? null
                          : () => _exportExcel('surveillants'),
                    ),
                    if (_canOrganize)
                      _FedButton(
                        label: 'Générer les n° de table',
                        gold: true,
                        busy: _working,
                        onPressed:
                            _total == 0 ? null : () => setState(() => _confirmTables = true),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _phase1Card(),
          _phase2Card(),
        ],
        // ── Registre ────────────────────────────────────────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  border:
                      Border(bottom: BorderSide(color: Color(0xFFEFF6FF))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'REGISTRE DE CANDIDATURE'
                      '${_activeType != null ? ' — ${_examTypeLabel(_activeType!).toUpperCase()}' : ''}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kNavy),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      onChanged: _onSearchChanged,
                      decoration: InputDecoration(
                        hintText:
                            'Rechercher (nom, matricule, n° de table, anonymat…)',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                      ),
                    ),
                  ],
                ),
              ),
              if (_loading)
                const _FedLoading()
              else if (_candidates.isEmpty)
                _FedEmpty(
                  icon: Icons.badge_outlined,
                  message: 'Aucun candidat.',
                  sub: _canManageCandidates
                      ? 'Ajoutez vos candidats (« Ajouter un candidat ») ou attendez '
                          'les listes officielles des écoles rattachées.'
                      : null,
                )
              else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: _candidates
                        .map((FederisCandidate c) => _candidateRow(c))
                        .toList(),
                  ),
                ),
            ],
          ),
        ),
        if (_canManageCandidates) ...<Widget>[
          const SizedBox(height: 12),
          _FedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _FedSectionTitle(
                    'Format des candidatures',
                    subtitle:
                        'Champs attendus : Prénom, Nom, Date de naissance, Sexe, '
                        'École, Matricule — Lieu de naissance, Téléphone et Email '
                        'sont optionnels.'),
                const SizedBox(height: 8),
                const Text(
                  'Les écoles rattachées transmettent leurs listes officielles depuis leur module '
                  'Examen ; les doublons (même identité ou matricule existant) sont ignorés par le '
                  'backend avec un rapport détaillé. Le matricule est généré automatiquement selon '
                  'le format défini dans Paramètres si laissé vide.',
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 5. ÉPREUVES ET DOCUMENTS — replica FederisEpreuvesPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatDocumentsSection extends ConsumerStatefulWidget {
  const PatronatDocumentsSection({super.key});

  @override
  ConsumerState<PatronatDocumentsSection> createState() =>
      _PatronatDocumentsSectionState();
}

class _PatronatDocumentsSectionState
    extends ConsumerState<PatronatDocumentsSection> {
  PatronatRepository? _repo;
  List<FederisEpreuve> _epreuves = const <FederisEpreuve>[];
  List<CatalogSubject> _subjectsCatalog = const <CatalogSubject>[];
  bool _loading = true;
  String _activeType = 'ALL';
  String? _headerHtml;
  bool _headerOpen = false;
  bool _headerSaving = false;
  final TextEditingController _headerCtrl = TextEditingController();
  bool _catalogueOpen = false;
  Map<String, dynamic>? _catalogue;
  bool _catalogueLoading = false;
  String? _openYear;
  String? _openCategory;

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canManage => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  List<FederisEpreuve> get _filtered => _activeType == 'ALL'
      ? _epreuves
      : _epreuves
          .where((FederisEpreuve e) => e.examType == _activeType)
          .toList();

  Map<String, int> get _typeCounts {
    final Map<String, int> counts = <String, int>{'ALL': _epreuves.length};
    for (final FederisEpreuve e in _epreuves) {
      final String key = e.examType ?? '';
      if (key.isNotEmpty) counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _headerCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      repo.epreuves(),
      repo.subjects(),
      repo.epreuvesHeader(),
    ]);
    if (!mounted) return;
    setState(() {
      _epreuves = out[0] as List<FederisEpreuve>;
      _subjectsCatalog = out[1] as List<CatalogSubject>;
      _headerHtml = sOf((out[2] as Map<String, dynamic>?)?['header']) ?? '';
      _headerCtrl.text = _headerHtml ?? '';
      _loading = false;
    });
  }

  // ── En-tête réutilisable ──────────────────────────────────────────────────

  Future<void> _saveHeader() async {
    setState(() => _headerSaving = true);
    try {
      await repo.updateEpreuvesHeader(<String, dynamic>{
        'header': _headerHtml ?? '',
      });
      _toast('En-tête enregistré.');
    } catch (e) {
      _toast(_fedErrMsg(e, 'Enregistrement de l\'en-tête impossible.'),
          error: true);
    }
    if (mounted) setState(() => _headerSaving = false);
  }

  // ── PDF d'une épreuve ─────────────────────────────────────────────────────

  Future<void> _downloadPdf(FederisEpreuve e) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF de l\'épreuve…',
      'Téléchargement de « ${e.subjectName ?? e.title} » lancé.',
      () async {
        final Uint8List? bytes = await repo.epreuvePdf(e.id);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName:
              'epreuve-${(e.subjectName ?? e.title).replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf',
          text: 'Épreuve « ${e.title} » — Academia Federis.',
        );
      },
    );
  }

  // ── Suppression ───────────────────────────────────────────────────────────

  Future<void> _delete(FederisEpreuve e) async {
    final bool ok = await _fedConfirm(
      context,
      title: 'Confirmer la suppression',
      message: 'Supprimer définitivement cette épreuve ?',
    );
    if (!ok) return;
    try {
      await repo.deleteEpreuve(e.id);
      _toast('Épreuve supprimée.');
      await _load();
    } catch (err) {
      _toast(_fedErrMsg(err, 'Suppression impossible.'), error: true);
    }
  }

  // ── Éditeur (création / modification) ─────────────────────────────────────

  Future<void> _openEditor({FederisEpreuve? existing}) async {
    final TextEditingController title =
        TextEditingController(text: existing?.title ?? '');
    final TextEditingController session =
        TextEditingController(text: existing?.year ?? '');
    final TextEditingController duration = TextEditingController();
    final TextEditingController maxScore = TextEditingController();
    final TextEditingController coefficient = TextEditingController();
    final TextEditingController footer = TextEditingController();
    final TextEditingController situation = TextEditingController();
    final TextEditingController tache = TextEditingController();
    final TextEditingController cle = TextEditingController();
    final TextEditingController grille = TextEditingController();
    String examCategory = existing?.examType ?? 'CEP';
    String? subjectId;
    String subjectText = existing?.subjectName ?? '';
    bool showIdentityFields = true;
    String? formError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dctx) => StatefulBuilder(
        builder: (BuildContext bctx, void Function(void Function()) setD) {
          List<(String, String)> subjectOptions() {
            final List<CatalogSubject> options = _subjectsCatalog
                .where((CatalogSubject s) => s.examType == examCategory)
                .toList();
            return <(String, String)>[
              ('', '— Aucune —'),
              for (final CatalogSubject s in options)
                (
                  s.id,
                  '${s.name}'
                  '${(s.series ?? '').isNotEmpty ? ' (${s.series})' : ''}'
                ),
              if (subjectId == null && subjectText.isNotEmpty)
                ('__custom__', '$subjectText (hors catalogue)'),
            ];
          }

          String getSubjectValue() {
            final List<(String, String)> opts = subjectOptions();
            if (subjectId != null &&
                opts.any(((String, String) o) => o.$1 == subjectId)) {
              return subjectId!;
            }
            if (subjectId == null && subjectText.isNotEmpty) return '__custom__';
            return '';
          }

          Future<void> submit() async {
            setD(() {
              saving = true;
              formError = null;
            });
            final String dur =
                _fedNormalizeDurationText(duration.text.trim());
            final Map<String, dynamic> payload = <String, dynamic>{
              'title': title.text.trim().isEmpty
                  ? 'Épreuve sans titre'
                  : title.text.trim(),
              'examCategory': examCategory,
              'subject': subjectText.isEmpty ? null : subjectText,
              'subjectId': subjectId,
              'sessionLabel': session.text.trim().isEmpty
                  ? null
                  : session.text.trim(),
              'durationLabel': dur.isEmpty ? null : dur,
              'maxScoreLabel':
                  maxScore.text.trim().isEmpty ? null : maxScore.text.trim(),
              'coefficient': coefficient.text.trim().isEmpty
                  ? null
                  : coefficient.text.trim(),
              'showIdentityFields': showIdentityFields,
              'customHeader': null,
              'situation':
                  situation.text.trim().isEmpty ? null : situation.text.trim(),
              'tache': tache.text.trim().isEmpty ? null : tache.text.trim(),
              'sections': <dynamic>[],
              'cleCorrection':
                  cle.text.trim().isEmpty ? null : cle.text.trim(),
              'grilleCorrection':
                  grille.text.trim().isEmpty ? null : grille.text.trim(),
              'footerText':
                  footer.text.trim().isEmpty ? null : footer.text.trim(),
              'labelStyle': <String, dynamic>{
                'bold': true,
                'underline': false,
                'italic': false,
                'fontSize': 12,
              },
              'copiesPerPage': 1,
              'watermarkMode': 'none',
              'watermarkText': null,
            }..removeWhere((String k, dynamic v) => v == null);
            try {
              if (existing == null) {
                await repo.createEpreuve(payload);
                _toast('Épreuve créée.');
              } else {
                await repo.updateEpreuve(existing.id, payload);
                _toast('Épreuve enregistrée.');
              }
              if (bctx.mounted) Navigator.of(bctx).pop();
              await _load();
            } catch (err) {
              setD(() {
                saving = false;
                formError = _fedErrMsg(err, 'Enregistrement impossible.');
              });
            }
          }

          return Dialog(
            backgroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: const BoxDecoration(
                        border: Border(
                            bottom: BorderSide(color: Color(0xFFF1F5F9))),
                      ),
                      child: Text(
                        existing == null
                            ? 'NOUVELLE ÉPREUVE'
                            : 'MODIFIER L\'ÉPREUVE',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (formError != null) ...<Widget>[
                            _FedBanner(text: formError!, error: true),
                            const SizedBox(height: 12),
                          ],
                          _FedField(
                            label: 'Titre de l\'épreuve *',
                            controller: title,
                            hint: 'Épreuve de Mathématiques — BEPC 2027',
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Laissez vide pour que le PDF affiche « ÉPREUVE : {matière} » centré.',
                            style: TextStyle(
                                fontSize: 10, color: Color(0xFF94A3B8)),
                          ),
                          const SizedBox(height: 12),
                          _FedDropdown(
                            label: 'Examen *',
                            value: examCategory,
                            items: _kCategoryFull.entries
                                .map((MapEntry<String, String> e) =>
                                    (e.key, e.value))
                                .toList(),
                            onChanged: (String? v) =>
                                setD(() => examCategory = v ?? 'CEP'),
                          ),
                          const SizedBox(height: 12),
                          _FedDropdown(
                            label: 'Matière',
                            value: getSubjectValue(),
                            items: subjectOptions(),
                            onChanged: (String? v) => setD(() {
                              if (v == null || v.isEmpty || v == '__custom__') {
                                subjectId = null;
                                if (v == '__custom__') return;
                                subjectText = '';
                              } else {
                                subjectId = v;
                                final CatalogSubject? opt = _subjectsCatalog
                                    .where((CatalogSubject s) => s.id == v)
                                    .cast<CatalogSubject?>()
                                    .firstOrNull;
                                subjectText = opt?.name ?? subjectText;
                              }
                            }),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: _FedField(
                                  label: 'Session',
                                  controller: session,
                                  hint: 'Session normale 2027',
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    _FedField(
                                      label: 'Durée',
                                      controller: duration,
                                      hint: '2h · 1h30 · ou 120 (minutes)',
                                      onChanged: (_) => setD(() {}),
                                    ),
                                    ValueListenableBuilder<TextEditingValue>(
                                      valueListenable: duration,
                                      builder: (BuildContext c2,
                                          TextEditingValue v, _) {
                                        final String? hint =
                                            _fedDurationInputHint(v.text);
                                        if (hint == null) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: Text(
                                            '= $hint sur l\'épreuve',
                                            style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF047857)),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: _FedField(
                                  label: 'Barème',
                                  controller: maxScore,
                                  hint: '20 pts',
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _FedField(
                                  label: 'Coefficient',
                                  controller: coefficient,
                                  hint: '3',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          CheckboxListTile(
                            value: showIdentityFields,
                            activeColor: _kNavy,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity:
                                ListTileControlAffinity.leading,
                            title: const Text(
                              'Afficher les champs « Nom / Prénoms » (pointillés) sur l\'épreuve',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569)),
                            ),
                            onChanged: (bool? v) => setD(
                                () => showIdentityFields = v ?? true),
                          ),
                          const SizedBox(height: 8),
                          _FedField(
                            label: 'Situation d\'évaluation (contexte)',
                            controller: situation,
                            hint: 'Contexte de l\'épreuve…',
                            maxLines: 3,
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Tâche',
                            controller: tache,
                            hint: 'Tâche demandée au candidat…',
                            maxLines: 2,
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Clé de correction (pages séparées)',
                            controller: cle,
                            hint: 'Réponses attendues, barème détaillé…',
                            maxLines: 2,
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Grille de correction (pages séparées)',
                            controller: grille,
                            hint: 'Grille critériée…',
                            maxLines: 2,
                          ),
                          const SizedBox(height: 12),
                          _FedField(
                            label: 'Pied de page de l\'épreuve',
                            controller: footer,
                            hint:
                                'Ex : « Le candidat traitera les trois problèmes »',
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: const BoxDecoration(
                        border: Border(
                            top: BorderSide(color: Color(0xFFF1F5F9))),
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.of(bctx).pop(),
                            child: const Text('Annuler'),
                          ),
                          if (existing != null)
                            _FedOutlineButton(
                              label: 'Générer le PDF',
                              icon: Icons.picture_as_pdf_outlined,
                              onPressed: () async {
                                Navigator.of(bctx).pop();
                                await _downloadPdf(existing);
                              },
                            ),
                          _FedButton(
                            label: existing == null
                                ? 'Créer l\'épreuve'
                                : 'Enregistrer',
                            gold: true,
                            busy: saving,
                            onPressed: submit,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Catalogue (année scolaire → examen → épreuves) ────────────────────────

  Future<void> _toggleCatalogue() async {
    final bool next = !_catalogueOpen;
    setState(() => _catalogueOpen = next);
    if (next && _catalogue == null) {
      setState(() => _catalogueLoading = true);
      final Map<String, dynamic>? cat = await repo.epreuvesCatalogue();
      if (!mounted) return;
      setState(() {
        _catalogue = cat;
        _catalogueLoading = false;
        final List<Map<String, dynamic>> years = listOf(cat?['years']);
        if (years.isNotEmpty && _openYear == null) {
          _openYear = (years
                      .where((Map<String, dynamic> y) => bOf(y['isActive']))
                      .cast<Map<String, dynamic>?>()
                      .firstOrNull ??
                  years.first)['academicYearId']
              as String?;
        }
      });
    }
  }

  Widget _catalogueRow(FederisEpreuve e) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(e.title,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: _kNavy)),
                Text(
                  <String?>[
                    e.subjectName,
                    e.year,
                  ]
                      .where((String? v) => v != null && v.isNotEmpty)
                      .join(' · '),
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
          _FedOutlineButton(
            label: 'PDF',
            icon: Icons.picture_as_pdf_outlined,
            onPressed: () => _downloadPdf(e),
          ),
        ],
      ),
    );
  }

  Widget _catalogueSection() {
    if (_catalogueLoading) {
      return const _FedLoading(label: 'Chargement du catalogue…');
    }
    final List<Map<String, dynamic>> network =
        listOf(_catalogue?['network']);
    final List<Map<String, dynamic>> years =
        listOf(_catalogue?['years']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (network.isNotEmpty) ...<Widget>[
          _FedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _FedSectionTitle(
                    'Vue d\'ensemble du réseau (patronat national)',
                    subtitle:
                        'Volumes d\'épreuves des patronats territoriaux rattachés.'),
                const SizedBox(height: 10),
                for (final Map<String, dynamic> n in network)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${sOf(n['name']) ?? 'Patronat'}'
                            '${sOf(n['territory']) != null ? ' · ${sOf(n['territory'])}' : ''}',
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _kNavy),
                          ),
                        ),
                        _FedChip('${iOf(n['totalEpreuves'])} épreuve(s)'),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (years.isEmpty)
          _FedEmpty(
            icon: Icons.local_library_outlined,
            message: 'Catalogue vide',
            sub: 'Les épreuves créées dans ce module sont automatiquement '
                'classées ici par année scolaire puis par examen '
                '(CEP, BEPC, Baccalauréat, CAP).',
          )
        else
          for (final Map<String, dynamic> year in years) ...<Widget>[
            _FedCard(
              padding: EdgeInsets.zero,
              margin: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  InkWell(
                    onTap: () => setState(() {
                      _openYear = _openYear ==
                              (year['academicYearId'] ?? '').toString()
                          ? null
                          : (year['academicYearId'] ?? '').toString();
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF7F9FC),
                        border: Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              'Année scolaire ${sOf(year['label']) ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy),
                            ),
                          ),
                          if (bOf(year['isActive']))
                            _FedChip('Active',
                                bg: const Color(0xFFDCFCE7),
                                fg: const Color(0xFF166534)),
                          const SizedBox(width: 8),
                          _FedChip(
                              '${iOf(year['total'])} épreuve${iOf(year['total']) > 1 ? 's' : ''}'),
                        ],
                      ),
                    ),
                  ),
                  if (_openYear == (year['academicYearId'] ?? '').toString())
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              for (final Map<String, dynamic> cat
                                  in listOf(year['categories']))
                                InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(() {
                                    _openCategory =
                                        _openCategory == (cat['code'] ?? '')
                                            ? null
                                            : (cat['code'] ?? '')
                                                .toString();
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: _openCategory ==
                                              (cat['code'] ?? '')
                                          ? _kNavy
                                          : Colors.white,
                                      borderRadius:
                                          BorderRadius.circular(10),
                                      border: Border.all(
                                          color: _openCategory ==
                                                  (cat['code'] ?? '')
                                              ? _kNavy
                                              : const Color(0xFFE2E8F0)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          '${sOf(cat['label']) ?? cat['code']}',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: _openCategory ==
                                                      (cat['code'] ?? '')
                                                  ? Colors.white
                                                  : _kNavy),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${iOf(cat['count'])}',
                                          style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: _openCategory ==
                                                      (cat['code'] ?? '')
                                                  ? Colors.white70
                                                  : _kSlate400),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (_openCategory != null) ...<Widget>[
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: <Widget>[
                                  for (final FederisEpreuve e in _epreuves
                                      .where((FederisEpreuve e) =>
                                          (e.examType ?? '') ==
                                          _openCategory))
                                    _catalogueRow(e),
                                  if (!_epreuves.any(
                                      (FederisEpreuve e) =>
                                          (e.examType ?? '') ==
                                          _openCategory))
                                    const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Text(
                                        'Aucune épreuve dans ce dossier.',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: _kSlate400),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
      ],
    );
  }

  // ── Rendu ─────────────────────────────────────────────────────────────────

  Widget _epreuveRow(FederisEpreuve e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(e.title,
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: _kNavy)),
                const SizedBox(height: 2),
                Text(
                  <String?>[e.subjectName, e.year]
                      .where((String? v) => v != null && v.isNotEmpty)
                      .join(' · '),
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    _FedChip(
                      e.examType != null && e.examType!.isNotEmpty
                          ? (_kCategoryFull[e.examType] ?? e.examType!)
                          : '—',
                      bg: const Color(0xFFF7F9FC),
                      fg: const Color(0xFF1E40AF),
                    ),
                    _FedChip('Année : ${e.year ?? '—'}',
                        bg: const Color(0xFFF7F9FC), fg: _kSlate600),
                  ],
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (_canManage)
                _FedOutlineButton(
                  label: 'Ouvrir',
                  onPressed: () => _openEditor(existing: e),
                ),
              _FedOutlineButton(
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                onPressed: () => _downloadPdf(e),
              ),
              if (_canManage)
                _FedOutlineButton(
                  label: 'Supprimer',
                  color: const Color(0xFFB91C1C),
                  onPressed: () => _delete(e),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Épreuves officielles'),
        PatronatSectionHeader(
          title: 'Épreuves et documents',
          subtitle:
              'Créez vos épreuves officielles (CEP, BEPC, Baccalauréat, CAP) — '
              'le catalogue par année scolaire est disponible ci-dessous.',
          trailing: _canManage
              ? _FedButton(
                  label: 'Nouvelle épreuve',
                  gold: true,
                  icon: Icons.add,
                  onPressed: () => _openEditor(),
                )
              : null,
        ),
        // ── En-tête réutilisable ────────────────────────────────────────────
        _FedCard(
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              InkWell(
                onTap: () =>
                    setState(() => _headerOpen = !_headerOpen),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'EN-TÊTE RÉUTILISABLE DES ÉPREUVES',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: _kNavy),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Définissez une fois l\'en-tête de votre patronat (logo, '
                            'mentions officielles, coordonnées) — il est appliqué '
                            'automatiquement à toutes vos épreuves.',
                            style: TextStyle(
                                fontSize: 11, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      _headerOpen
                          ? 'MASQUER'
                          : ((_headerHtml ?? '').isNotEmpty
                              ? 'DÉFINI — MODIFIER'
                              : 'DÉFINIR'),
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E40AF)),
                    ),
                  ],
                ),
              ),
              if (_headerOpen) ...<Widget>[
                const SizedBox(height: 10),
                TextField(
                  maxLines: 4,
                  enabled: _canManage,
                  controller: _headerCtrl,
                  onChanged: (String v) => _headerHtml = v,
                  decoration: InputDecoration(
                    hintText:
                        'En-tête officiel du patronat (ex : RÉPUBLIQUE… / logo / coordonnées…)',
                    isDense: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                ),
                if (_canManage) ...<Widget>[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _FedButton(
                      label: 'Enregistrer l\'en-tête',
                      gold: true,
                      busy: _headerSaving,
                      onPressed: _saveHeader,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        // ── Filtre par type d'examen ────────────────────────────────────────
        _FedTypeTabs(
          active: _activeType,
          counts: _typeCounts,
          includeAll: true,
          onSelect: (String t) => setState(() => _activeType = t),
        ),
        const SizedBox(height: 12),
        if (_loading)
          const _FedLoading()
        else if (_filtered.isEmpty)
          _FedEmpty(
            icon: Icons.folder_shared_outlined,
            message: 'Aucune épreuve pour le moment.',
            sub: _canManage ? 'Créez votre première épreuve officielle.' : null,
          )
        else
          for (final FederisEpreuve e in _filtered) _epreuveRow(e),
        const SizedBox(height: 12),
        // ── Catalogue (année → examen → épreuves) ───────────────────────────
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              InkWell(
                onTap: _toggleCatalogue,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'CATALOGUE DES ÉPREUVES (PAR ANNÉE SCOLAIRE)',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: _kNavy),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Classées par année scolaire puis par examen '
                            '(CEP, BEPC, Baccalauréat, CAP).',
                            style: TextStyle(
                                fontSize: 11, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      _catalogueOpen
                          ? Icons.expand_less
                          : Icons.expand_more,
                      color: _kNavy,
                    ),
                  ],
                ),
              ),
              if (_catalogueOpen) ...<Widget>[
                const SizedBox(height: 12),
                _catalogueSection(),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 6. BANQUE D'ÉPREUVES — replica FederisQuestionBankPage.tsx
// ═════════════════════════════════════════════════════════════════════════════

class PatronatQuestionBankSection extends ConsumerStatefulWidget {
  const PatronatQuestionBankSection({super.key});

  @override
  ConsumerState<PatronatQuestionBankSection> createState() =>
      _PatronatQuestionBankSectionState();
}

class _PatronatQuestionBankSectionState
    extends ConsumerState<PatronatQuestionBankSection> {
  PatronatRepository? _repo;
  List<QuestionBankResource> _resources = const <QuestionBankResource>[];
  List<FederisEpreuve> _catalogueEpreuves = const <FederisEpreuve>[];
  Map<String, dynamic>? _catalogue;
  bool _loading = true;
  bool _working = false;
  String _tab = 'ressources'; // 'ressources' | 'catalogue'
  String _filterSubject = 'Tous les sujets';
  String _search = '';
  bool _showCreate = false;
  String? _openYear;
  String? _openCategory;
  bool _catalogueLoading = false;

  final TextEditingController _fTitle = TextEditingController();
  final TextEditingController _fSubject = TextEditingController();
  final TextEditingController _fClassLevel = TextEditingController();
  final TextEditingController _fExamType = TextEditingController();
  final TextEditingController _fFileUrl = TextEditingController();
  final TextEditingController _fDescription = TextEditingController();
  String _fResourceType = 'EXAM_PAPER';
  String _fAccessLevel = 'RESTRICTED';
  String? _formError;

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  bool get _canManage => canWritePatronat(_role, 'exam_org');

  String get _role => ref.read(authControllerProvider).user?.role ?? '';

  List<String> get _subjectFilters {
    final Set<String> set = <String>{};
    for (final QuestionBankResource r in _resources) {
      if ((r.subjectName ?? '').isNotEmpty) set.add(r.subjectName!);
    }
    final List<String> list = set.toList()..sort();
    return <String>['Tous les sujets', ...list];
  }

  List<QuestionBankResource> get _filtered {
    return _resources.where((QuestionBankResource r) {
      if (_filterSubject != 'Tous les sujets' &&
          r.subjectName != _filterSubject) {
        return false;
      }
      if (_search.trim().isNotEmpty) {
        final String q = _search.trim().toLowerCase();
        final String haystack =
            '${r.title} ${r.subjectName ?? ''} ${r.year ?? ''} ${r.examType ?? ''}'
                .toLowerCase();
        if (!haystack.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _fTitle.dispose();
    _fSubject.dispose();
    _fClassLevel.dispose();
    _fExamType.dispose();
    _fFileUrl.dispose();
    _fDescription.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor: error ? const Color(0xFFDC2626) : null,
    ));
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<QuestionBankResource> resources = await repo.questionBank();
    if (!mounted) return;
    setState(() {
      _resources = resources;
      _loading = false;
    });
  }

  // ── Recensement ───────────────────────────────────────────────────────────

  Future<void> _submitCreate() async {
    final String title = _fTitle.text.trim();
    if (title.length < 3) {
      setState(() => _formError =
          'Le titre est requis (3 caractères minimum)');
      return;
    }
    if (_fFileUrl.text.trim().isEmpty) {
      setState(() => _formError =
          'Le document est requis (fichier ou URL https)');
      return;
    }
    setState(() {
      _working = true;
      _formError = null;
    });
    try {
      await repo.createQuestionBankResource(<String, dynamic>{
        'title': title,
        'resourceType': _fResourceType,
        'fileUrl': _fFileUrl.text.trim(),
        'accessLevel': _fAccessLevel,
        if (_fSubject.text.trim().isNotEmpty)
          'subject': _fSubject.text.trim(),
        if (_fClassLevel.text.trim().isNotEmpty)
          'classLevel': _fClassLevel.text.trim(),
        if (_fExamType.text.trim().isNotEmpty)
          'examType': _fExamType.text.trim(),
        if (_fDescription.text.trim().isNotEmpty)
          'description': _fDescription.text.trim(),
      }..removeWhere((String k, dynamic v) => v == null));
      _toast('« $title » recensé dans la banque d\'épreuves.');
      _fTitle.clear();
      _fSubject.clear();
      _fClassLevel.clear();
      _fExamType.clear();
      _fFileUrl.clear();
      _fDescription.clear();
      setState(() => _showCreate = false);
      await _load();
    } catch (e) {
      setState(() {
        _working = false;
        _formError = _fedErrMsg(e, 'Recensement impossible.');
      });
      return;
    }
    if (mounted) setState(() => _working = false);
  }

  // ── Statut / suppression ──────────────────────────────────────────────────

  Future<void> _changeStatus(QuestionBankResource r, String status) async {
    try {
      await repo.updateQuestionBankResource(
          r.id, <String, dynamic>{'status': status});
      _toast(status == 'LOCKED'
          ? '« ${r.title} » verrouillé — accès bloqué jusqu\'à délibération.'
          : status == 'VALIDATED'
              ? '« ${r.title} » validé.'
              : '« ${r.title} » remis en brouillon.');
      await _load();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Modification impossible.'), error: true);
    }
  }

  Future<void> _delete(QuestionBankResource r) async {
    final bool ok = await _fedConfirm(
      context,
      title: 'Retirer de la banque',
      message: 'Retirer « ${r.title} » de la banque d\'épreuves ?',
    );
    if (!ok) return;
    try {
      await repo.deleteQuestionBankResource(r.id);
      _toast('« ${r.title} » retiré de la banque.');
      await _load();
    } catch (e) {
      _toast(_fedErrMsg(e, 'Suppression impossible.'), error: true);
    }
  }

  // ── Catalogue ─────────────────────────────────────────────────────────────

  Future<void> _loadCatalogue() async {
    setState(() => _catalogueLoading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      repo.epreuvesCatalogue(),
      repo.epreuves(),
    ]);
    if (!mounted) return;
    final Map<String, dynamic>? cat = out[0] as Map<String, dynamic>?;
    setState(() {
      _catalogue = cat;
      _catalogueEpreuves = out[1] as List<FederisEpreuve>;
      _catalogueLoading = false;
      final List<Map<String, dynamic>> years = listOf(cat?['years']);
      if (years.isNotEmpty && _openYear == null) {
        _openYear = (years
                    .where((Map<String, dynamic> y) => bOf(y['isActive']))
                    .cast<Map<String, dynamic>?>()
                    .firstOrNull ??
                years.first)['academicYearId']
            as String?;
      }
    });
  }

  Future<void> _downloadPdf(FederisEpreuve e) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF de l\'épreuve…',
      'Téléchargement de « ${e.title} » lancé.',
      () async {
        final Uint8List? bytes = await repo.epreuvePdf(e.id);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName:
              'epreuve-${(e.subjectName ?? e.title).replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf',
          text: 'Épreuve « ${e.title} » — Academia Federis.',
        );
      },
    );
  }

  // ── Rendu ressources ──────────────────────────────────────────────────────

  Widget _resourceRow(QuestionBankResource r) {
    final (Color, Color, String) badge = _bankStatusBadge(r.status);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.description_outlined,
                size: 20, color: _kNavy),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(r.title,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kNavy)),
                const SizedBox(height: 2),
                Text(
                  <String?>[
                    r.subjectName,
                    r.year,
                    r.examType,
                    r.createdAt != null ? _fedDateFr(r.createdAt) : null,
                  ]
                      .where((String? v) => v != null && v.isNotEmpty)
                      .join('  •  '),
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate400),
                ),
                Text(_bankAccessLabel(r.access),
                    style: const TextStyle(
                        fontSize: 10, color: Color(0xFF94A3B8))),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              _FedChip(badge.$3, bg: badge.$1, fg: badge.$2),
              if (_canManage) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  children: <Widget>[
                    if ((r.status ?? '').toUpperCase() == 'DRAFT')
                      IconButton(
                        tooltip: 'Valider',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.check,
                            size: 18, color: Color(0xFF15803D)),
                        onPressed: () =>
                            _changeStatus(r, 'VALIDATED'),
                      ),
                    if ((r.status ?? '').toUpperCase() == 'VALIDATED')
                      IconButton(
                        tooltip: 'Verrouiller (bloque l\'accès)',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.lock_outline,
                            size: 18, color: Color(0xFFB91C1C)),
                        onPressed: () => _changeStatus(r, 'LOCKED'),
                      ),
                    if ((r.status ?? '').toUpperCase() == 'LOCKED')
                      IconButton(
                        tooltip: 'Déverrouiller',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.lock_open,
                            size: 18, color: Color(0xFFB45309)),
                        onPressed: () =>
                            _changeStatus(r, 'VALIDATED'),
                      ),
                    IconButton(
                      tooltip: 'Retirer de la banque',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: _kSlate500),
                      onPressed: () => _delete(r),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _createform() {
    if (!_showCreate || !_canManage) return const SizedBox.shrink();
    return _FedCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const _FedSectionTitle('Recenser une épreuve'),
          if (_formError != null) ...<Widget>[
            const SizedBox(height: 10),
            _FedBanner(text: _formError!, error: true),
          ],
          const SizedBox(height: 12),
          _FedField(
            label: 'Titre *',
            controller: _fTitle,
            hint: 'Ex : Mathématiques — BAC D 2027 (session principale)',
          ),
          const SizedBox(height: 12),
          _FedDropdown(
            label: 'Type de ressource',
            value: _fResourceType,
            items: <(String, String)>[
              ('EXAM_PAPER', 'Sujet d\'examen'),
              ('CORRECTION', 'Correction'),
              ('RESOURCE', 'Ressource'),
            ],
            onChanged: (String? v) =>
                setState(() => _fResourceType = v ?? 'EXAM_PAPER'),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _FedField(
                    label: 'Matière',
                    controller: _fSubject,
                    hint: 'Ex : Mathématiques'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FedField(
                    label: 'Classe / niveau',
                    controller: _fClassLevel,
                    hint: 'Ex : BAC D, BEPC, CEP'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _FedField(
                    label: 'Session / type d\'examen',
                    controller: _fExamType,
                    hint: 'Ex : Session 2027'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FedDropdown(
                  label: 'Niveau d\'accès',
                  value: _fAccessLevel,
                  items: <(String, String)>[
                    ('RESTRICTED', 'Accès restreint'),
                    ('PUBLIC', 'Accès public'),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _fAccessLevel = v ?? 'RESTRICTED'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _FedField(
            label: 'Document (URL https) *',
            controller: _fFileUrl,
            hint: 'https://… (si le document est hébergé)',
          ),
          const SizedBox(height: 12),
          _FedField(
            label: 'Description (optionnel)',
            controller: _fDescription,
            hint: 'Consignes, chapitres couverts…',
            maxLines: 2,
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: _FedButton(
              label: 'Recenser dans la banque',
              gold: true,
              busy: _working,
              onPressed: _submitCreate,
            ),
          ),
        ],
      ),
    );
  }

  // ── Rendu catalogue ───────────────────────────────────────────────────────

  Widget _catalogueSection() {
    if (_catalogueLoading) {
      return const _FedLoading(label: 'Chargement du catalogue…');
    }
    final List<Map<String, dynamic>> network =
        listOf(_catalogue?['network']);
    final List<Map<String, dynamic>> years =
        listOf(_catalogue?['years']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (network.isNotEmpty) ...<Widget>[
          _FedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const _FedSectionTitle(
                    'Vue d\'ensemble du réseau (patronat national)',
                    subtitle:
                        'Volumes d\'épreuves des patronats territoriaux rattachés.'),
                const SizedBox(height: 10),
                for (final Map<String, dynamic> n in network)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${sOf(n['name']) ?? 'Patronat'}'
                            '${sOf(n['territory']) != null ? ' · ${sOf(n['territory'])}' : ''}',
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _kNavy),
                          ),
                        ),
                        _FedChip('${iOf(n['totalEpreuves'])}'),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (years.isEmpty)
          _FedEmpty(
            icon: Icons.local_library_outlined,
            message: 'Catalogue vide',
            sub: 'Les épreuves créées dans le module « Épreuves et documents » '
                'sont automatiquement classées ici par année scolaire puis par '
                'examen (CEP, BEPC, Baccalauréat, CAP).',
          )
        else
          for (final Map<String, dynamic> year in years) ...<Widget>[
            _FedCard(
              padding: EdgeInsets.zero,
              margin: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  InkWell(
                    onTap: () => setState(() {
                      _openYear = _openYear ==
                              (year['academicYearId'] ?? '').toString()
                          ? null
                          : (year['academicYearId'] ?? '').toString();
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF7F9FC),
                        border: Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              'Année scolaire ${sOf(year['label']) ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy),
                            ),
                          ),
                          if (bOf(year['isActive']))
                            _FedChip('Active',
                                bg: const Color(0xFFDCFCE7),
                                fg: const Color(0xFF166534)),
                          const SizedBox(width: 8),
                          _FedChip(
                              '${iOf(year['total'])} épreuve${iOf(year['total']) > 1 ? 's' : ''}'),
                        ],
                      ),
                    ),
                  ),
                  if (_openYear == (year['academicYearId'] ?? '').toString())
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              for (final Map<String, dynamic> cat
                                  in listOf(year['categories']))
                                InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(() {
                                    _openCategory =
                                        _openCategory == (cat['code'] ?? '')
                                            ? null
                                            : (cat['code'] ?? '')
                                                .toString();
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: _openCategory ==
                                              (cat['code'] ?? '')
                                          ? _kNavy
                                          : Colors.white,
                                      borderRadius:
                                          BorderRadius.circular(10),
                                      border: Border.all(
                                          color: _openCategory ==
                                                  (cat['code'] ?? '')
                                              ? _kNavy
                                              : const Color(0xFFE2E8F0)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          '${sOf(cat['label']) ?? cat['code']}',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: _openCategory ==
                                                      (cat['code'] ?? '')
                                                  ? Colors.white
                                                  : _kNavy),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${iOf(cat['count'])}',
                                          style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: _openCategory ==
                                                      (cat['code'] ?? '')
                                                  ? Colors.white70
                                                  : _kSlate400),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (_openCategory != null) ...<Widget>[
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: <Widget>[
                                  for (final FederisEpreuve e in _catalogueEpreuves
                                      .where((FederisEpreuve e) =>
                                          (e.examType ?? '') ==
                                          _openCategory))
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 8),
                                      child: Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: <Widget>[
                                                Text(e.title,
                                                    style: const TextStyle(
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: _kNavy)),
                                                Text(
                                                  <String?>[
                                                    e.subjectName,
                                                    e.year,
                                                  ]
                                                      .where((String? v) =>
                                                          v != null &&
                                                          v.isNotEmpty)
                                                      .join(' · '),
                                                  style: const TextStyle(
                                                      fontSize: 10.5,
                                                      color: Color(0xFF94A3B8)),
                                                ),
                                              ],
                                            ),
                                          ),
                                          _FedOutlineButton(
                                            label: 'PDF',
                                            icon:
                                                Icons.picture_as_pdf_outlined,
                                            onPressed: () => _downloadPdf(e),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (!_catalogueEpreuves.any(
                                      (FederisEpreuve e) =>
                                          (e.examType ?? '') ==
                                          _openCategory))
                                    const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Text(
                                        'Aucune épreuve dans ce dossier.',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: _kSlate400),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        PatronatSectionHeader(
          title: 'Banque des Épreuves',
          subtitle: 'Sujets d\'examens et épreuves officielles du patronat.',
          trailing: _canManage && _tab == 'ressources'
              ? _FedButton(
                  label: _showCreate ? 'Annuler' : 'Proposer un Sujet',
                  gold: true,
                  icon: _showCreate ? Icons.close : Icons.add,
                  onPressed: () =>
                      setState(() => _showCreate = !_showCreate),
                )
              : null,
        ),
        // ── Onglets segmentés Ressources | Catalogue ────────────────────────
        _FedCard(
          padding: const EdgeInsets.all(6),
          child: Row(
            children: <Widget>[
              Expanded(child: _moduleTab('ressources', 'Ressources')),
              Expanded(child: _moduleTab('catalogue', 'Catalogue')),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_tab == 'ressources') ...<Widget>[
          if (_showCreate) _createform(),
          // Explorateur : filtres par sujet
          _FedCard(
            margin: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String f in _subjectFilters)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _filterSubject = f),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: _filterSubject == f
                            ? _kNavy
                            : const Color(0xFFF7F9FC),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        f,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _filterSubject == f
                              ? Colors.white
                              : _kSlate500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _FedCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    border: Border(
                        bottom: BorderSide(color: Color(0xFFEFF6FF))),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'SUJETS RECENSÉS (${_filtered.length})',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _kNavy),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: TextField(
                          onChanged: (String v) =>
                              setState(() => _search = v),
                          decoration: InputDecoration(
                            hintText: 'Rechercher...',
                            prefixIcon:
                                const Icon(Icons.search, size: 16),
                            isDense: true,
                            border: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(10)),
                            contentPadding:
                                const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  const _FedLoading()
                else if (_filtered.isEmpty)
                  _FedEmpty(
                    icon: Icons.local_library_outlined,
                    message: 'Aucune épreuve recensée pour ce filtre.',
                    sub: _canManage
                        ? 'Recensez vos premiers sujets pour alimenter la banque.'
                        : 'Le coordonnateur ou l\'organisateur recensera les sujets.',
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: _filtered
                          .map((QuestionBankResource r) =>
                              _resourceRow(r))
                          .toList(),
                    ),
                  ),
              ],
            ),
          ),
        ] else ...<Widget>[
          _catalogueSection(),
        ],
      ],
    );
  }

  Widget _moduleTab(String id, String label) {
    final bool active = _tab == id;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        setState(() => _tab = id);
        if (id == 'catalogue' && _catalogue == null && !_catalogueLoading) {
          _loadCatalogue();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: active
              ? <BoxShadow>[
                  BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? _kNavy : _kSlate500,
          ),
        ),
      ),
    );
  }
}

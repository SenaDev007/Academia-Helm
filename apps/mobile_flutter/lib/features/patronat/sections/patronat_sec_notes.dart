// ═══════════════════════════════════════════════════════════════════════════
// SECTIONS NOTES, SAISIE & DÉLIBÉRATION — ACADÉMIA FEDERIS (application
// patronat) — Task 5-e — parité 100 % avec les pages web suivantes :
//
//   apps/web-app/src/components/federis/FederisGradesPage.tsx        → PatronatGradesSection
//   apps/web-app/src/components/federis/FederisGradeSheetTab.tsx     → onglet « Saisie des notes »
//   apps/web-app/src/components/federis/FederisGradeRegistryTab.tsx  → onglet « Registre des notes »
//   apps/web-app/src/components/federis/FederisGradeRelevesTab.tsx   → onglet « Relevés de notes »
//   apps/web-app/src/components/federis/FederisGradeLiveTab.tsx      → onglet « Suivi temps réel »
//   apps/web-app/src/components/federis/FederisSaisiePage.tsx        → PatronatSaisieSection
//   apps/web-app/src/components/federis/FederisDeliberationsPage.tsx → PatronatDeliberationsSection
//
// Chaque section réplique le flux web : mêmes libellés français (onglets,
// boutons, colonnes, messages), même logique de soumission/rouverture des
// notes (bulkGrades + submitGrades + reopenGrades), même modèle de calcul
// (primaire simple / secondaire pondérée — miroir de grade-computations.ts),
// même workflow de délibération (lancer → cas limites → clôturer → publier),
// même lien public de consultation (créer / prolonger / révoquer) et mêmes
// exports PDF (relevePdf / relevesAllPdf via ExportService). Seules les
// méthodes réellement présentes dans `patronat_repository.dart` sont appelées.
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:typed_data';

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

/// Ordre canonique des types d'examen (FederisGradesPage.EXAM_TYPES).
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

String _examStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '—';
  return _kExamStatusLabels[status] ??
      _kExamStatusLabels[status.toUpperCase()] ??
      status;
}

/// Modèle de saisie par type (FederisGradesPage.TYPE_MODEL_LABEL).
const Map<String, String> _kTypeModelLabels = <String, String>{
  'CEP': 'Saisie du primaire — sans coefficients',
  'BEPC': 'Saisie du secondaire — avec coefficients',
  'BAC': 'Saisie du secondaire — avec coefficients',
  'CAP': 'Saisie du secondaire — avec coefficients',
};

/// Modèle de calcul par défaut (FederisDeliberationsPage.TYPE_MODEL_LABEL).
const Map<String, String> _kDelibModelLabels = <String, String>{
  'CEP': 'Moyenne simple — primaire (sans coefficients)',
  'BEPC': 'Moyenne pondérée — secondaire (avec coefficients)',
  'BAC': 'Moyenne pondérée — secondaire (avec coefficients)',
  'CAP': 'Moyenne pondérée — secondaire (avec coefficients)',
};

/// Statuts d'une affectation de suivi live (FederisGradeLiveTab.STATUS_LABELS).
const Map<String, (String, Color, Color)> _kLiveStatusLabels =
    <String, (String, Color, Color)>{
  'NOT_STARTED': ('À commencer', Color(0xFFF1F5F9), Color(0xFF475569)),
  'IN_PROGRESS': ('En cours', Color(0xFFEFF6FF), Color(0xFF1E40AF)),
  'SUBMITTED': ('Soumis', Color(0xFFF0FDF4), Color(0xFF15803D)),
};

/// Durées du lien public de consultation (FederisDeliberationsPage — T26).
const List<(int, String)> _kLinkDurations = <(int, String)>[
  (24, '24 heures'),
  (72, '3 jours'),
  (168, '1 semaine'),
  (360, '15 jours'),
  (720, '30 jours (recommandé)'),
  (2160, '3 mois'),
  (8760, '1 an'),
];
const int _kDefaultLinkHours = 720;

const List<String> _kMonthsFr = <String>[
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

const Color _kNavy = kFederisNavy900;
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);

/// Liste tolérante de maps (chaînes dynamiques du backend).
List<Map<String, dynamic>> _mapList(dynamic data) {
  final List<dynamic> list = data is List ? data : const <dynamic>[];
  return list.whereType<Map<String, dynamic>>().toList();
}

// ── Formats de nombres (miroir de grade-computations.ts) ─────────────────────

double _round2(num n) => ((n * 100).roundToDouble()) / 100;

/// fmtNote web : 15 → « 15 », 12.5 → « 12,50 », null → « — ».
String _fmtNote(num? n) {
  if (n == null) return '—';
  if (n % 1 == 0) return n.toInt().toString();
  return n.toStringAsFixed(2).replaceFirst('.', ',');
}

/// Seuil affiché : String(passMark).replace('.', ',') web.
String _fmtNumPlain(num n) => n.toString().replaceFirst('.', ',');

/// Taux en pourcentage à 1 décimale (« 72,5 % ») ou « — ».
String _fmtPct(num? v) =>
    v == null ? '—' : '${v.toStringAsFixed(1).replaceFirst('.', ',')} %';

/// Appréciation (échelle du secondaire Helm — appreciationFor web).
String _appreciationFor(num? average) {
  if (average == null) return '—';
  if (average >= 16) return 'Très Bien';
  if (average >= 14) return 'Bien';
  if (average >= 12) return 'Assez Bien';
  if (average >= 10) return 'Passable';
  if (average >= 8) return 'Insuffisant';
  return 'Faible';
}

// ── Dates & temps relatifs ───────────────────────────────────────────────────

String _fmtDateFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')} ${_kMonthsFr[d.month - 1]} ${d.year}';
}

/// Temps restant avant expiration (« 29 jour(s) », « expiré »…).
String? _timeLeft(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return null;
  final Duration diff = d.difference(DateTime.now());
  if (diff.isNegative) return 'expiré';
  final int hours = diff.inHours;
  if (hours < 1) return "moins d'une heure";
  if (hours < 24) return '$hours heure(s)';
  return '${diff.inDays} jour(s)';
}

/// « à l'instant », « il y a N min », « il y a N h », date (timeAgo web).
String _timeAgo(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final int min = DateTime.now().difference(d).inMinutes;
  if (min < 1) return "à l'instant";
  if (min < 60) return 'il y a $min min';
  final int h = min ~/ 60;
  if (h < 24) return 'il y a $h h';
  return _fmtDateFr(iso);
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets UI partagés (transposition des classes tailwind fed-card /
// fed-btn-navy / fed-btn-gold / fed-input-light du portail web)
// ─────────────────────────────────────────────────────────────────────────────

/// fed-card — carte blanche à bordure grise.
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

enum _BannerTone { error, notice, warn, info }

/// Bandeau message (notice verte / erreur rouge / avertissement ambre / info).
class _FedBanner extends StatelessWidget {
  const _FedBanner(this.text, {this.tone = _BannerTone.notice, this.trailing});

  final String text;
  final _BannerTone tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final (Color, Color, Color) c = switch (tone) {
      _BannerTone.error => (
          const Color(0xFFFEF2F2),
          const Color(0xFFFECACA),
          const Color(0xFF991B1B)
        ),
      _BannerTone.notice => (
          const Color(0xFFECFDF5),
          const Color(0xFFA7F3D0),
          const Color(0xFF065F46)
        ),
      _BannerTone.warn => (
          const Color(0xFFFFFBEB),
          const Color(0xFFFDE68A),
          const Color(0xFF92400E)
        ),
      _BannerTone.info => (
          const Color(0xFFEFF6FF),
          const Color(0xFFBFDBFE),
          const Color(0xFF1E40AF)
        ),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.$1,
        border: Border.all(color: c.$2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.$3,
                height: 1.45,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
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
      margin: const EdgeInsets.only(bottom: 6),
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
            style: const TextStyle(
                fontSize: 11, color: _kSlate500, height: 1.4),
          ),
        ],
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
    this.success = false,
    this.warn = false,
    this.indigo = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool gold;
  final bool busy;
  final IconData? icon;
  final bool danger;
  final bool success;
  final bool warn;
  final bool indigo;

  @override
  Widget build(BuildContext context) {
    final Color bg = danger
        ? const Color(0xFFDC2626)
        : success
            ? const Color(0xFF16A34A)
            : warn
                ? const Color(0xFFF59E0B)
                : indigo
                    ? const Color(0xFF4F46E5)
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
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
    this.borderColor,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;
  final Color color;
  final Color? borderColor;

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
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: (borderColor ?? const Color(0xFFCBD5E1))
                    .withValues(alpha: 0.8)),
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
              style: const TextStyle(
                  fontSize: 11.5, color: _kSlate500, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

/// Chargement générique.
class _FedLoading extends StatelessWidget {
  const _FedLoading(this.label);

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

/// Champ de recherche dense (fed-input-light + loupe).
class _FedSearchField extends StatelessWidget {
  const _FedSearchField({required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      onChanged: onChanged,
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle:
            const TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1)),
        prefixIcon:
            const Icon(Icons.search, size: 16, color: _kSlate400),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

/// Champ de saisie dense (fed-input-light) — libellé optionnel.
class _FedField extends StatelessWidget {
  const _FedField({
    required this.controller,
    this.label,
    this.hint,
    this.enabled = true,
    this.maxLength,
    this.keyboardType,
    this.onChanged,
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;
  final bool enabled;
  final int? maxLength;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final TextField field = TextField(
      controller: controller,
      enabled: enabled,
      maxLength: maxLength,
      keyboardType: keyboardType,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      decoration: InputDecoration(
        counterText: '',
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
      ),
    );
    if (label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            label!.toUpperCase(),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: _kSlate400,
            ),
          ),
        ),
        field,
      ],
    );
  }
}

/// Sélecteur fed-input-light.
class _FedDropdown extends StatelessWidget {
  const _FedDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    this.label,
    this.enabled = true,
  });

  final String value;
  final List<(String, String)> items;
  final ValueChanged<String?> onChanged;
  final String? label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final DropdownButtonFormField<String> field = DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      onChanged: enabled ? onChanged : null,
      style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF1E293B)),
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
    );
    if (label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            label!.toUpperCase(),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: _kSlate400,
            ),
          ),
        ),
        field,
      ],
    );
  }
}

/// Onglets CEP | BEPC | Baccalauréat | CAP (pattern FederisGradesPage).
class _FedTypeTabs extends StatelessWidget {
  const _FedTypeTabs({
    required this.active,
    required this.onSelect,
    this.counts = const <String, int>{},
  });

  final String? active;
  final ValueChanged<String> onSelect;
  final Map<String, int> counts;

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
        for (final (String, String) t in _kExamTypes) _tab(t.$1, t.$2),
      ],
    );
  }
}

/// Sous-onglets du module (Saisie | Registre | …) — style web.
class _FedSubTabs extends StatelessWidget {
  const _FedSubTabs({
    required this.items,
    required this.active,
    required this.onSelect,
  });

  final List<(String, String)> items;
  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final (String, String) t in items)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onSelect(t.$1),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: active == t.$1
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: active == t.$1
                        ? _kNavy
                        : const Color(0xFFE2E8F0)),
                boxShadow: active == t.$1
                    ? <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                t.$2.toUpperCase(),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: active == t.$1 ? _kNavy : _kSlate500,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Mini statistique (cartes compteur des bandeaux web).
class _FedStatBox extends StatelessWidget {
  const _FedStatBox({
    required this.label,
    required this.value,
    this.color = _kNavy,
    this.bg = const Color(0xFFF7F9FC),
    this.border = const Color(0xFFDBEAFE),
  });

  final String label;
  final String value;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: color)),
            const SizedBox(height: 2),
            Text(label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _kSlate400)),
          ],
        ),
      ),
    );
  }
}

/// Confirmation pro (remplace les window.confirm / inline du web) avec
/// détails, avertissement et note — pattern FederisConfirmModal.
Future<bool> _fedConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirmer',
  bool danger = false,
  bool gold = false,
  List<(String, String)> details = const <(String, String)>[],
  String? warning,
  String? note,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: danger
              ? const Color(0xFFB91C1C)
              : gold
                  ? const Color(0xFF854D0E)
                  : _kNavy,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(message,
                style:
                    const TextStyle(fontSize: 12.5, height: 1.5)),
            if (details.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              for (final (String, String) d in details)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 118,
                        child: Text(d.$1.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: _kSlate400)),
                      ),
                      Expanded(
                        child: Text(d.$2,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ),
            ],
            if (warning != null) ...<Widget>[
              const SizedBox(height: 10),
              _FedBanner(warning, tone: _BannerTone.warn),
            ],
            if (note != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(note,
                  style: const TextStyle(
                      fontSize: 11, color: _kSlate500, height: 1.45)),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: danger
                  ? const Color(0xFFDC2626)
                  : gold
                      ? const Color(0xFFB45309)
                      : _kNavy,
            ),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}

// ─────────────────────────────────────────────────────────────────────────────
// Calculs de notes (miroir exact de `grade-computations.ts` web)
// ─────────────────────────────────────────────────────────────────────────────

const double _kCepCmMax = 18; // CEP_CM_MAX
const double _kCepCpMax = 2; // CEP_CP_MAX

class _GCell {
  double? score;
  bool isAbsent;
  double? cm;
  double? cp;
  _GCell({this.score, this.isAbsent = false, this.cm, this.cp});
}

class _GSubject {
  final String id;
  final String code;
  final String name;
  final double coefficient;
  final double maxScore;
  final bool epreuvePrepared;
  final String? preparedSource;
  final double passingScore;
  final bool perfectionnement;
  const _GSubject({
    required this.id,
    required this.code,
    required this.name,
    required this.coefficient,
    required this.maxScore,
    required this.epreuvePrepared,
    this.preparedSource,
    this.passingScore = 10,
    this.perfectionnement = false,
  });

  factory _GSubject.fromJson(Map<String, dynamic> j) => _GSubject(
        id: (j['id'] ?? '').toString(),
        code: (j['code'] ?? j['name'] ?? '').toString(),
        name: (j['name'] ?? j['code'] ?? '').toString(),
        coefficient: nOf(j['coefficient'] ?? j['coef']) ?? 1,
        maxScore: nOf(j['maxScore'] ?? j['scale']) ?? 20,
        epreuvePrepared: j['epreuvePrepared'] == null
            ? true
            : bOf(j['epreuvePrepared']),
        preparedSource: sOf(j['preparedSource']),
        passingScore: nOf(j['passingScore']) ?? 10,
        perfectionnement: bOf(j['perfectionnement']),
      );
}

class _GCandidate {
  final String id;
  final String firstName;
  final String lastName;
  final String matricule;
  final String? anonymatCode;
  final String? gender;
  final String school;
  final String? centerCode;
  final String? roomCode;
  final String? tableNumber;
  final Map<String, _GCell> scores;
  const _GCandidate({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    this.anonymatCode,
    this.gender,
    required this.school,
    this.centerCode,
    this.roomCode,
    this.tableNumber,
    required this.scores,
  });

  String get fullName => '$lastName $firstName'.trim();
}

class _GComputed {
  final double total;
  final int nbEval;
  final double? average;
  final double totalCoef;
  final double totalNotesCoef;
  final double? finalAverage;
  const _GComputed({
    required this.total,
    required this.nbEval,
    this.average,
    required this.totalCoef,
    required this.totalNotesCoef,
    this.finalAverage,
  });
}

/// computeTotals — les ABSENTS sont exclus de tous les calculs.
_GComputed _computeTotals(
    Map<String, _GCell> scores, List<_GSubject> subjects, bool simple) {
  double total = 0;
  int nbEval = 0;
  double totalCoef = 0;
  double totalNotesCoef = 0;
  for (final _GSubject subject in subjects) {
    final _GCell? cell = scores[subject.id];
    if (cell == null || cell.isAbsent || cell.score == null) continue;
    final double score = cell.score!.clamp(0.0, subject.maxScore);
    final double coef = subject.coefficient;
    total += score;
    nbEval += 1;
    totalCoef += coef;
    totalNotesCoef += score * coef;
  }
  final double? average = nbEval > 0 ? _round2(total / nbEval) : null;
  final double? ponder =
      totalCoef > 0 ? _round2(totalNotesCoef / totalCoef) : null;
  return _GComputed(
    total: _round2(total),
    nbEval: nbEval,
    average: average,
    totalCoef: _round2(totalCoef),
    totalNotesCoef: _round2(totalNotesCoef),
    finalAverage: simple ? average : ponder,
  );
}

/// denseRanks — rangs denses (ex æquo) par moyenne retenue décroissante.
Map<String, int> _denseRanks(List<(String, double?)> entries) {
  final List<(String, double)> vals = <(String, double)>[
    for (final (String, double?) e in entries)
      if (e.$2 != null) (e.$1, e.$2!),
  ]..sort(((String, double) a, (String, double) b) => b.$2.compareTo(a.$2));
  final Map<String, int> ranks = <String, int>{};
  int currentRank = 0;
  double? previous;
  for (final (String, double) entry in vals) {
    if (previous == null || entry.$2 != previous) {
      currentRank += 1;
      previous = entry.$2;
    }
    ranks[entry.$1] = currentRank;
  }
  return ranks;
}

/// withCepDetail — scission d'une note /20 héritée en CM (/18) + CP (/2).
_GCell _withCepDetail(_GCell cell) {
  if (cell.isAbsent) return cell;
  if (cell.cm != null) return cell;
  if (cell.score == null) {
    return _GCell(score: null, isAbsent: false, cm: null, cp: null);
  }
  final double cm = _round2(cell.score!.clamp(0.0, _kCepCmMax));
  final double cp = _round2((cell.score! - cm).clamp(0.0, double.infinity));
  return _GCell(score: cell.score, isAbsent: false, cm: cm, cp: cp);
}

/// cepNote — note /20 affichée d'une cellule CEP = CM + CP.
double? _cepNote(_GCell? cell) {
  if (cell == null || cell.isAbsent) return cell?.score;
  if (cell.cm == null) return cell.score;
  return _round2(cell.cm! + (cell.cp ?? 0));
}

/// candidateDisplayName — identité ou anonymat.
(String, String) _candidateDisplayName(_GCandidate c, bool anonymous) {
  if (anonymous) {
    return (
      c.anonymatCode ?? 'Sans anonymat',
      c.anonymatCode != null ? 'Identité masquée' : c.matricule
    );
  }
  return (c.fullName, c.matricule);
}

String _genderShort(String? g) {
  if (g == 'FEMALE' || g == 'F') return 'F';
  if (g == 'MALE' || g == 'M') return 'M';
  return '—';
}

// ─────────────────────────────────────────────────────────────────────────────
// Modèles de réponses API (parsing tolérant des payloads bruts du repository)
// ─────────────────────────────────────────────────────────────────────────────

class _SheetExam {
  final String code;
  final String name;
  final String examType;
  final bool isPrimary;
  const _SheetExam({
    required this.code,
    required this.name,
    required this.examType,
    required this.isPrimary,
  });
}

class _SheetRules {
  final double passMark;
  final double rescueMark;
  final String averageModel;
  final bool isCustom;
  final bool averageModelCustom;
  const _SheetRules({
    required this.passMark,
    required this.rescueMark,
    required this.averageModel,
    required this.isCustom,
    required this.averageModelCustom,
  });

  factory _SheetRules.fromJson(Map<String, dynamic> j) => _SheetRules(
        passMark: nOf(j['passMark']) ?? 10,
        rescueMark: nOf(j['rescueMark']) ?? 9.5,
        averageModel: (j['averageModel'] ?? '').toString(),
        isCustom: bOf(j['isCustom']),
        averageModelCustom: bOf(j['averageModelCustom']),
      );
}

class _SheetSession {
  final int draftCount;
  final int submittedCount;
  final bool allSubmitted;
  final bool locked;
  final bool editable;
  const _SheetSession({
    required this.draftCount,
    required this.submittedCount,
    required this.allSubmitted,
    required this.locked,
    required this.editable,
  });
}

class _SheetFilling {
  final int gradedCells;
  final int totalCells;
  final int absentCells;
  final int fullyGraded;
  const _SheetFilling({
    required this.gradedCells,
    required this.totalCells,
    required this.absentCells,
    required this.fullyGraded,
  });
}

class _SheetData {
  final _SheetExam exam;
  final _SheetRules? rules;
  final List<_GSubject> subjects;
  final _SheetSession session;
  final _SheetFilling filling;
  final List<_GCandidate> candidates;
  const _SheetData({
    required this.exam,
    this.rules,
    required this.subjects,
    required this.session,
    required this.filling,
    required this.candidates,
  });
}

_GCell _parseCell(dynamic v) {
  if (v is! Map<String, dynamic>) {
    return _GCell(score: nOf(v), isAbsent: false);
  }
  return _GCell(
    score: nOf(v['score']),
    isAbsent: bOf(v['isAbsent']),
    cm: nOf(v['cm']),
    cp: nOf(v['cp']),
  );
}

/// GET /federis/exams/:examId/grades/sheet — payload web (FederisGradeSheetTab).
_SheetData? _parseSheet(dynamic raw) {
  if (raw is! Map<String, dynamic>) return null;
  final Map<String, dynamic> exam =
      (raw['exam'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final String examType = (exam['examType'] ?? '').toString();
  final bool isPrimary =
      bOf(exam['isPrimary']) || examType.toUpperCase() == 'CEP';
  final Map<String, dynamic>? rules = raw['rules'] as Map<String, dynamic>?;
  final List<_GSubject> subjects =
      _mapList(raw['subjects']).map(_GSubject.fromJson).toList();
  final List<_GCandidate> candidates = _mapList(raw['candidates'])
      .map((Map<String, dynamic> j) {
        final Map<String, dynamic> rawScores =
            (j['scores'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
        final Map<String, _GCell> scores = rawScores.map<String, _GCell>(
            (String k, dynamic v) => MapEntry<String, _GCell>(k, _parseCell(v)));
        return _GCandidate(
          id: (j['id'] ?? '').toString(),
          firstName: (j['firstName'] ?? '').toString(),
          lastName: (j['lastName'] ?? '').toString(),
          matricule: (j['matricule'] ?? '').toString(),
          anonymatCode: sOf(j['anonymatCode']),
          gender: sOf(j['gender']),
          school: (j['school'] ?? '').toString(),
          centerCode: sOf(j['centerCode']),
          roomCode: sOf(j['roomCode']),
          tableNumber: sOf(j['tableNumber']),
          scores: scores,
        );
      })
      .toList();
  final Map<String, dynamic> session =
      (raw['session'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> filling =
      (raw['filling'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  return _SheetData(
    exam: _SheetExam(
      code: (exam['code'] ?? exam['name'] ?? '').toString(),
      name: (exam['name'] ?? exam['code'] ?? '').toString(),
      examType: examType,
      isPrimary: isPrimary,
    ),
    rules: rules == null ? null : _SheetRules.fromJson(rules),
    subjects: subjects,
    session: _SheetSession(
      draftCount: iOf(session['draftCount']),
      submittedCount: iOf(session['submittedCount']),
      allSubmitted: bOf(session['allSubmitted']),
      locked: bOf(session['locked']),
      editable: session['editable'] == null ? true : bOf(session['editable']),
    ),
    filling: _SheetFilling(
      gradedCells: iOf(filling['gradedCells']),
      totalCells: iOf(filling['totalCells']),
      absentCells: iOf(filling['absentCells']),
      fullyGraded: iOf(filling['fullyGraded']),
    ),
    candidates: candidates,
  );
}

// ── Suivi temps réel (GET /federis/exams/:examId/grades/live) ────────────────

class _LiveSubject {
  final String id;
  final String code;
  final String name;
  final bool epreuvePrepared;
  const _LiveSubject({
    required this.id,
    required this.code,
    required this.name,
    required this.epreuvePrepared,
  });
}

class _LiveAssignment {
  final String id;
  final String teacherName;
  final String? phone;
  final String? centerCode;
  final String? centerName;
  final String? roomCode;
  final int scopeCandidates;
  final int cellsTotal;
  final int cellsEntered;
  final int cellsSubmitted;
  final String? lastActivityAt;
  final String status;
  final String? accountLogin;
  final String? accountStatus;
  const _LiveAssignment({
    required this.id,
    required this.teacherName,
    this.phone,
    this.centerCode,
    this.centerName,
    this.roomCode,
    required this.scopeCandidates,
    required this.cellsTotal,
    required this.cellsEntered,
    required this.cellsSubmitted,
    this.lastActivityAt,
    required this.status,
    this.accountLogin,
    this.accountStatus,
  });
}

class _LiveActivity {
  final String candidateName;
  final String? tableNumber;
  final String subjectName;
  final double score;
  final bool isAbsent;
  final String status;
  final String by;
  final String? at;
  const _LiveActivity({
    required this.candidateName,
    this.tableNumber,
    required this.subjectName,
    required this.score,
    required this.isAbsent,
    required this.status,
    required this.by,
    this.at,
  });
}

class _LiveGlobal {
  final int candidates;
  final int subjectsPrepared;
  final int cellsTotal;
  final int cellsEntered;
  final int cellsSubmitted;
  final int secretaries;
  const _LiveGlobal({
    required this.candidates,
    required this.subjectsPrepared,
    required this.cellsTotal,
    required this.cellsEntered,
    required this.cellsSubmitted,
    required this.secretaries,
  });
}

class _LiveData {
  final String examCode;
  final List<_LiveSubject> subjects;
  final List<_LiveAssignment> assignments;
  final List<_LiveActivity> recentActivity;
  final _LiveGlobal global;
  const _LiveData({
    required this.examCode,
    required this.subjects,
    required this.assignments,
    required this.recentActivity,
    required this.global,
  });
}

_LiveData? _parseLive(dynamic raw) {
  if (raw is! Map<String, dynamic>) return null;
  final Map<String, dynamic> exam =
      (raw['exam'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> global =
      (raw['global'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  return _LiveData(
    examCode: (exam['code'] ?? exam['name'] ?? '').toString(),
    subjects: _mapList(raw['subjects'])
        .map((Map<String, dynamic> j) => _LiveSubject(
              id: (j['id'] ?? '').toString(),
              code: (j['code'] ?? j['name'] ?? '').toString(),
              name: (j['name'] ?? j['code'] ?? '').toString(),
              epreuvePrepared: j['epreuvePrepared'] == null
                  ? true
                  : bOf(j['epreuvePrepared']),
            ))
        .toList(),
    assignments: _mapList(raw['assignments'])
        .map((Map<String, dynamic> j) {
          final Map<String, dynamic>? center = j['center'] as Map<String, dynamic>?;
          final Map<String, dynamic>? room = j['room'] as Map<String, dynamic>?;
          final Map<String, dynamic>? account =
              j['account'] as Map<String, dynamic>?;
          return _LiveAssignment(
            id: (j['id'] ?? '').toString(),
            teacherName: (j['teacherName'] ?? nameOf(j)).toString(),
            phone: sOf(j['phone']),
            centerCode: sOf(center?['code'] ?? j['centerCode']),
            centerName: sOf(center?['name'] ?? j['centerName']),
            roomCode: sOf(room?['code'] ?? j['roomCode']),
            scopeCandidates: iOf(j['scopeCandidates']),
            cellsTotal: iOf(j['cellsTotal']),
            cellsEntered: iOf(j['cellsEntered']),
            cellsSubmitted: iOf(j['cellsSubmitted']),
            lastActivityAt: sOf(j['lastActivityAt']),
            status: (j['status'] ?? 'NOT_STARTED').toString(),
            accountLogin: sOf(account?['login']),
            accountStatus: sOf(account?['status']),
          );
        })
        .toList(),
    recentActivity: _mapList(raw['recentActivity'])
        .map((Map<String, dynamic> j) => _LiveActivity(
              candidateName: (j['candidateName'] ?? nameOf(j)).toString(),
              tableNumber: sOf(j['tableNumber']),
              subjectName: (j['subjectName'] ?? '').toString(),
              score: nOf(j['score']) ?? 0,
              isAbsent: bOf(j['isAbsent']),
              status: (j['status'] ?? '').toString(),
              by: (j['by'] ?? '').toString(),
              at: sOf(j['at']),
            ))
        .toList(),
    global: _LiveGlobal(
      candidates: iOf(global['candidates']),
      subjectsPrepared: iOf(global['subjectsPrepared']),
      cellsTotal: iOf(global['cellsTotal']),
      cellsEntered: iOf(global['cellsEntered']),
      cellsSubmitted: iOf(global['cellsSubmitted']),
      secretaries: iOf(global['secretaries']),
    ),
  );
}

// ── Délibération (GET /federis/exams/:examId/deliberation/board) ─────────────

class _BoardRow {
  final String candidateId;
  final String matricule;
  final String fullName;
  final String school;
  final double? moyenne;
  final String? mention;
  final String decision;
  final String decisionLabel;
  final String source;
  final bool releveDispatched;
  const _BoardRow({
    required this.candidateId,
    required this.matricule,
    required this.fullName,
    required this.school,
    this.moyenne,
    this.mention,
    required this.decision,
    required this.decisionLabel,
    required this.source,
    required this.releveDispatched,
  });

  factory _BoardRow.fromJson(Map<String, dynamic> j) => _BoardRow(
        candidateId: (j['candidateId'] ?? j['id'] ?? '').toString(),
        matricule: (j['matricule'] ?? '').toString(),
        fullName: (j['fullName'] ?? nameOf(j)).toString(),
        school: (j['school'] ?? '').toString(),
        moyenne: nOf(j['moyenne'] ?? j['average']),
        mention: sOf(j['mention']),
        decision: (j['decision'] ?? '').toString(),
        decisionLabel: (j['decisionLabel'] ?? '').toString(),
        source: (j['source'] ?? '').toString(),
        releveDispatched: bOf(j['releveDispatched']),
      );
}

class _BoardCase {
  final String id;
  final String reason;
  final String decision;
  final String? comments;
  final String firstName;
  final String lastName;
  final String matricule;
  final double? average;
  const _BoardCase({
    required this.id,
    required this.reason,
    required this.decision,
    this.comments,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    this.average,
  });

  String get candidateName => '$lastName $firstName'.trim();
}

class _BoardDeliberation {
  final String id;
  final String? juryName;
  final String status;
  final int passedCount;
  final int failedCount;
  final double? successRate;
  final double? passMark;
  final double? rescueMark;
  final int pendingCases;
  final List<_BoardCase> cases;
  const _BoardDeliberation({
    required this.id,
    this.juryName,
    required this.status,
    required this.passedCount,
    required this.failedCount,
    this.successRate,
    this.passMark,
    this.rescueMark,
    required this.pendingCases,
    required this.cases,
  });
}

class _BoardPublicLink {
  final bool active;
  final String? token;
  final String? expiresAt;
  final String? revokedAt;
  final int? durationHours;
  const _BoardPublicLink({
    required this.active,
    this.token,
    this.expiresAt,
    this.revokedAt,
    this.durationHours,
  });
}

class _BoardData {
  final String examCode;
  final String examName;
  final String examStatus;
  final bool isPrimary;
  final _SheetRules rules;
  final int totalCandidates;
  final int admissibles;
  final int ajournes;
  final int enAttente;
  final double? successRate;
  final bool hasNotes;
  final int gradedCells;
  final int absentCells;
  final _BoardDeliberation? deliberation;
  final int dispatchedCount;
  final String? lastDispatchAt;
  final int dispatchSchools;
  final _BoardPublicLink? publicLink;
  final List<_BoardRow> admissibleRows;
  final List<_BoardRow> ajourneRows;
  const _BoardData({
    required this.examCode,
    required this.examName,
    required this.examStatus,
    required this.isPrimary,
    required this.rules,
    required this.totalCandidates,
    required this.admissibles,
    required this.ajournes,
    required this.enAttente,
    this.successRate,
    required this.hasNotes,
    required this.gradedCells,
    required this.absentCells,
    this.deliberation,
    required this.dispatchedCount,
    this.lastDispatchAt,
    required this.dispatchSchools,
    this.publicLink,
    required this.admissibleRows,
    required this.ajourneRows,
  });
}

_BoardData? _parseBoard(dynamic raw) {
  if (raw is! Map<String, dynamic>) return null;
  final Map<String, dynamic> exam =
      (raw['exam'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> rulesMap =
      (raw['rules'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> stats =
      (raw['stats'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> filling =
      (raw['filling'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic> dispatch =
      (raw['dispatch'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
  final Map<String, dynamic>? linkRaw =
      raw['publicLink'] as Map<String, dynamic>?;
  final Map<String, dynamic>? delibRaw =
      raw['deliberation'] as Map<String, dynamic>?;
  final String examStatus = (exam['status'] ?? '').toString();
  final int graded = iOf(filling['gradedCells']);
  final int absent = iOf(filling['absentCells']);
  return _BoardData(
    examCode: (exam['code'] ?? exam['name'] ?? '').toString(),
    examName: (exam['name'] ?? exam['code'] ?? '').toString(),
    examStatus: examStatus,
    isPrimary: bOf(exam['isPrimary']) ||
        ((exam['examType'] ?? '').toString().toUpperCase() == 'CEP'),
    rules: _SheetRules.fromJson(rulesMap),
    totalCandidates: iOf(stats['totalCandidates']),
    admissibles: iOf(stats['admissibles']),
    ajournes: iOf(stats['ajournes']),
    enAttente: iOf(stats['enAttente']),
    successRate: nOf(stats['successRate']),
    hasNotes: graded + absent > 0,
    gradedCells: graded,
    absentCells: absent,
    deliberation: delibRaw == null ? null : _parseDeliberation(delibRaw),
    dispatchedCount: iOf(dispatch['dispatchedCount']),
    lastDispatchAt: sOf(dispatch['lastDispatchAt']),
    dispatchSchools: iOf(dispatch['schoolsCount']),
    publicLink: linkRaw == null
        ? null
        : _BoardPublicLink(
            active: linkRaw['active'] == null ? true : bOf(linkRaw['active']),
            token: sOf(linkRaw['token']),
            expiresAt: sOf(linkRaw['expiresAt']),
            revokedAt: sOf(linkRaw['revokedAt']),
            durationHours: iOf(linkRaw['durationHours']),
          ),
    admissibleRows:
        _mapList(raw['admissibles']).map(_BoardRow.fromJson).toList(),
    ajourneRows: _mapList(raw['ajournes']).map(_BoardRow.fromJson).toList(),
  );
}

_BoardDeliberation _parseDeliberation(Map<String, dynamic> j) {
  return _BoardDeliberation(
    id: (j['id'] ?? '').toString(),
    juryName: sOf(j['juryName']),
    status: (j['status'] ?? 'IN_PROGRESS').toString(),
    passedCount: iOf(j['passedCount']),
    failedCount: iOf(j['failedCount']),
    successRate: nOf(j['successRate']),
    passMark: nOf(j['thresholds']?['passMark']),
    rescueMark: nOf(j['thresholds']?['rescueMark']),
    pendingCases: iOf(j['pendingCases']),
    cases: _mapList(j['cases'])
        .map((Map<String, dynamic> c) => _BoardCase(
              id: (c['id'] ?? '').toString(),
              reason: (c['reason'] ?? '').toString(),
              decision: (c['decision'] ?? 'PENDING').toString(),
              comments: sOf(c['comments']),
              firstName: (c['candidate']?['firstName'] ?? '').toString(),
              lastName: (c['candidate']?['lastName'] ?? '').toString(),
              matricule: (c['candidate']?['matricule'] ?? '').toString(),
              average: nOf(c['average']),
            ))
        .toList(),
  );
}

/// Pastille de décision (decisionPill web) — (label, bg, fg).
(String, Color, Color) _decisionPill(_BoardRow row) {
  switch (row.decision) {
    case 'ADMIS':
      return (
        row.source == 'PROJECTION' ? 'Admis (projeté)' : 'Admis',
        const Color(0xFFDCFCE7),
        const Color(0xFF166534)
      );
    case 'AJOURNE':
      return (
        row.decisionLabel.isEmpty ? 'Ajourné' : row.decisionLabel,
        const Color(0xFFFEE2E2),
        const Color(0xFFB91C1C)
      );
    case 'EN_ATTENTE':
      return ('Cas du jury', const Color(0xFFFEF3C7), const Color(0xFF92400E));
    default:
      return (
        row.decisionLabel.isEmpty ? 'Ajourné (non évalué)' : row.decisionLabel,
        const Color(0xFFF1F5F9),
        const Color(0xFF475569)
      );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sélecteur d'examen partagé (onglets type + campagne — pattern web)
// ─────────────────────────────────────────────────────────────────────────────

class _NotesExamSelector extends StatelessWidget {
  const _NotesExamSelector({
    required this.loading,
    required this.visibleTypes,
    required this.activeType,
    required this.typeCounts,
    required this.onSwitchType,
    required this.typeExams,
    required this.examId,
    required this.onExamChanged,
    this.modelLabel,
    this.workflow,
    this.trailing,
  });

  final bool loading;
  final List<(String, String)> visibleTypes;
  final String? activeType;
  final Map<String, int> typeCounts;
  final ValueChanged<String> onSwitchType;
  final List<FederisExam> typeExams;
  final String? examId;
  final ValueChanged<String?> onExamChanged;
  final String? modelLabel;
  final (String, Color, Color)? workflow;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return _FedCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Text(
          'Chargement des campagnes…',
          style: TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w700, color: _kSlate400),
        ),
      );
    }
    if (visibleTypes.isEmpty) {
      return _FedCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Text(
          "Aucun examen — créez d'abord une campagne dans le module Examens nationaux.",
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w700, color: _kSlate500),
        ),
      );
    }
    final FederisExam? selected = typeExams
        .where((FederisExam e) => e.id == examId)
        .firstOrNull;
    return Column(
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: _FedTypeTabs(
            active: activeType,
            counts: typeCounts,
            onSelect: onSwitchType,
          ),
        ),
        if (examId != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedCard(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Text('CAMPAGNE',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: _kSlate400)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: typeExams.length == 1
                          ? Text(
                              '${selected?.label ?? selected?.examType ?? ''}'
                              '${selected?.session != null ? ' — ${selected!.session}' : ''}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy),
                            )
                          : DropdownButtonFormField<String>(
                              value: examId,
                              isExpanded: true,
                              onChanged: onExamChanged,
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
                              items: typeExams
                                  .map((FederisExam e) =>
                                      DropdownMenuItem<String>(
                                        value: e.id,
                                        child: Text(
                                          '${e.label ?? e.examType}'
                                          '${e.session != null ? ' — ${e.session}' : ''}'
                                          ' (${_examStatusLabel(e.status)})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                            ),
                    ),
                  ],
                ),
                if (modelLabel != null || workflow != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      if (modelLabel != null)
                        _FedChip(modelLabel!,
                            bg: const Color(0xFFEFF6FF),
                            fg: const Color(0xFF1E40AF)),
                      if (workflow != null)
                        _FedChip(workflow!.$1,
                            bg: workflow!.$2, fg: workflow!.$3),
                      if (trailing != null) trailing!,
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 1. SECTION NOTES ET MOYENNES — réplique de FederisGradesPage.tsx + ses
//    sous-onglets (FederisGradeSheetTab / FederisGradeRegistryTab /
//    FederisGradeRelevesTab / FederisGradeLiveTab).
// ═════════════════════════════════════════════════════════════════════════════

class PatronatGradesSection extends ConsumerStatefulWidget {
  const PatronatGradesSection({super.key});

  @override
  ConsumerState<PatronatGradesSection> createState() =>
      _PatronatGradesSectionState();
}

class _PatronatGradesSectionState extends ConsumerState<PatronatGradesSection> {
  PatronatRepository? _repo;
  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  List<FederisExam> _exams = <FederisExam>[];
  bool _examsLoading = true;
  String? _examId;
  String _subTab = 'saisie'; // saisie | registre | releves | live
  int _version = 0; // « subjectsVersion » web — recharge les sous-onglets
  bool _manageOpen = false;
  bool _subjectsLoading = false;
  bool _workingSubject = false;
  List<ExamSubject> _examSubjects = <ExamSubject>[];
  String? _subjectError;
  String? _subjectNotice;
  String _role = '';

  @override
  void initState() {
    super.initState();
    _role = ref.read(authControllerProvider).user?.role ?? '';
    _loadExams();
  }

  bool get _canManage => canWritePatronat(_role, 'candidates');

  Future<void> _loadExams() async {
    setState(() => _examsLoading = true);
    final List<FederisExam> exams = await repo.exams();
    String? firstId;
    if (exams.isNotEmpty) {
      // Premier examen du premier type visible (pattern web switchType).
      final Map<String, List<FederisExam>> grouped = _grouped;
      for (final (String, String) t in _kExamTypes) {
        final List<FederisExam>? list = grouped[t.$1];
        if (list != null && list.isNotEmpty) {
          firstId = list.first.id;
          break;
        }
      }
      firstId ??= exams.first.id;
    }
    if (!mounted) return;
    setState(() {
      _exams = exams;
      _examId = firstId;
      _subTab = 'saisie';
      _examsLoading = false;
    });
    await _loadExamSubjects();
  }

  Map<String, List<FederisExam>> get _grouped {
    final Map<String, List<FederisExam>> map = <String, List<FederisExam>>{};
    for (final FederisExam ex in _exams) {
      map.putIfAbsent(ex.examType, () => <FederisExam>[]).add(ex);
    }
    return map;
  }

  FederisExam? get _selectedExam =>
      _exams.where((FederisExam e) => e.id == _examId).firstOrNull;
  String? get _activeType => _selectedExam?.examType;
  List<FederisExam> get _typeExams =>
      _activeType == null ? const <FederisExam>[] : (_grouped[_activeType!] ?? const <FederisExam>[]);
  List<(String, String)> get _visibleTypes => <(String, String)>[
        for (final (String, String) t in _kExamTypes)
          if ((_grouped[t.$1] ?? const <FederisExam>[]).isNotEmpty) t,
      ];
  int _typeCount(String type) => (_grouped[type] ?? const <FederisExam>[])
      .fold(0, (int sum, FederisExam e) => sum + e.candidatesCount);

  double get _totalCoefficients => _examSubjects
      .fold(0.0, (double sum, ExamSubject s) => sum + s.coefficient);

  void _switchType(String type) {
    final List<FederisExam>? list = _grouped[type];
    if (list == null || list.isEmpty) return;
    _selectExam(list.first.id);
  }

  void _selectExam(String id) {
    setState(() {
      _examId = id;
      _subTab = 'saisie';
      _manageOpen = false;
      _subjectError = null;
      _subjectNotice = null;
    });
    _loadExamSubjects();
  }

  Future<void> _loadExamSubjects() async {
    final String? examId = _examId;
    if (examId == null) return;
    setState(() => _subjectsLoading = true);
    final List<ExamSubject> subjects = await repo.examSubjects(examId);
    if (!mounted) return;
    setState(() {
      _examSubjects = subjects;
      _subjectsLoading = false;
    });
  }

  Future<void> _initSubjects() async {
    final String? examId = _examId;
    if (examId == null || _workingSubject) return;
    setState(() {
      _workingSubject = true;
      _subjectError = null;
      _subjectNotice = null;
    });
    try {
      await repo.initExamSubjects(examId);
      await _loadExamSubjects();
      if (!mounted) return;
      setState(() {
        _subjectNotice = 'Matières officielles initialisées.';
        _version += 1;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _subjectError = 'Initialisation impossible.');
    } finally {
      if (mounted) setState(() => _workingSubject = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final FederisExam? selected = _selectedExam;
    final bool showCoefKpi =
        _activeType != null && _activeType != 'CEP';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module notes et moyennes'),
        const PatronatSectionHeader(
          title: 'Notes et moyennes',
          subtitle:
              'Saisie des notes et registre des moyennes, examen par examen.',
        ),
        SizedBox(
          height: 96,
          child: Row(
            children: <Widget>[
              Expanded(
                child: PatronatKpiCard(
                  label: 'Candidats',
                  value: '${selected?.candidatesCount ?? 0}',
                  icon: Icons.groups,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PatronatKpiCard(
                  label: 'Matières',
                  value: '${_examSubjects.length}',
                  icon: Icons.menu_book,
                ),
              ),
              if (showCoefKpi) ...<Widget>[
                const SizedBox(width: 10),
                Expanded(
                  child: PatronatKpiCard(
                    label: 'Σ coefficients',
                    value: _fmtNote(_totalCoefficients),
                    icon: Icons.calculate,
                    color: kFederisGold600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _NotesExamSelector(
          loading: _examsLoading,
          visibleTypes: _visibleTypes,
          activeType: _activeType,
          typeCounts: <String, int>{
            for (final (String, String) t in _kExamTypes) t.$1: _typeCount(t.$1),
          },
          onSwitchType: _switchType,
          typeExams: _typeExams,
          examId: _examId,
          onExamChanged: _selectExam,
          modelLabel: _activeType == null ? null : _kTypeModelLabels[_activeType],
          trailing: _canManage
              ? InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _manageOpen = !_manageOpen),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: _kNavy.withValues(alpha: 0.2)),
                    ),
                    child: Text(
                      (_manageOpen
                              ? 'Fermer les matières'
                              : 'Matières et coefficients')
                          .toUpperCase(),
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: _kNavy),
                    ),
                  ),
                )
              : null,
        ),
        if (_examId != null && _manageOpen && _canManage) ...<Widget>[
          const SizedBox(height: 14),
          _manageSubjectsPanel(),
        ],
        if (_examId != null) ...<Widget>[
          const SizedBox(height: 14),
          _FedSubTabs(
            active: _subTab,
            onSelect: (String k) => setState(() => _subTab = k),
            items: const <(String, String)>[
              ('saisie', 'Saisie des notes'),
              ('registre', 'Registre des notes'),
              ('releves', 'Relevés de notes'),
              ('live', 'Suivi temps réel'),
            ],
          ),
          const SizedBox(height: 14),
          if (_subTab == 'saisie')
            _GradesSheetTab(
              key: ValueKey<String>('saisie-$_examId-$_version'),
              repo: repo,
              examId: _examId!,
              canWrite: _canManage,
              onManageSubjects: () => setState(() => _manageOpen = true),
            ),
          if (_subTab == 'registre')
            _GradesRegistryTab(
              key: ValueKey<String>('registre-$_examId-$_version'),
              repo: repo,
              examId: _examId!,
            ),
          if (_subTab == 'releves')
            _RelevesPanel(
              key: ValueKey<String>('releves-$_examId-$_version'),
              repo: repo,
              examId: _examId!,
              examTag: selected?.label ?? selected?.examType ?? 'examen',
              onNeedDeliberation: null,
              deliberationReady: null,
            ),
          if (_subTab == 'live')
            _GradesLiveTab(
              key: ValueKey<String>('live-$_examId'),
              repo: repo,
              examId: _examId!,
            ),
        ],
      ],
    );
  }

  /// Panneau « Matières et coefficients » (FederisGradesPage.manageOpen) —
  /// affichage des matières de l'examen + initialisation du jeu officiel.
  Widget _manageSubjectsPanel() {
    final bool isPrimary = _activeType == 'CEP';
    return _FedCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _FedSectionTitle(
                  'Matières et coefficients',
                  subtitle: isPrimary
                      ? 'CEP — modèle du primaire : les coefficients ne sont pas utilisés dans les calculs (moyenne simple).'
                      : 'BEPC / BAC / CAP — modèle du secondaire : chaque note est pondérée par le coefficient de la matière (moyenne = Σ(note × coef) / Σ(coef)).',
                ),
              ),
              const SizedBox(width: 10),
              _FedButton(
                label: 'Initialiser depuis le catalogue',
                busy: _workingSubject,
                onPressed: _initSubjects,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_subjectsLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Chargement des matières…',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate400)),
            )
          else if (_examSubjects.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                border:
                    Border.all(color: const Color(0xFFFDE68A)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Aucune matière définie pour cette campagne',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E))),
                  const SizedBox(height: 4),
                  Text(
                    "Initialisez le jeu officiel du type d'examen — indispensable avant la saisie des notes.",
                    style: TextStyle(
                        fontSize: 11,
                        color: const Color(0xFFB45309).withValues(alpha: 0.9)),
                  ),
                ],
              ),
            )
          else
            Column(
              children: <Widget>[
                for (final ExamSubject s in _examSubjects)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F9FC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: <Widget>[
                        _FedChip(s.id.length > 6 ? s.id.substring(0, 6) : s.id,
                            mono: true),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1E293B)),
                          ),
                        ),
                        _FedChip('Coef ${_fmtNumPlain(s.coefficient)}',
                            bg: const Color(0xFFFFFBEB),
                            fg: const Color(0xFFB45309)),
                        const SizedBox(width: 6),
                        _FedChip('Barème /${_fmtNumPlain(s.maxScore)}',
                            bg: const Color(0xFFF1F5F9), fg: _kSlate600),
                        const SizedBox(width: 6),
                        _FedChip(
                          s.prepared ? 'Épreuve prête' : 'Épreuve à préparer',
                          bg: s.prepared
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFFFFBEB),
                          fg: s.prepared
                              ? const Color(0xFF047857)
                              : const Color(0xFFB45309),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          if (_subjectError != null) ...<Widget>[
            const SizedBox(height: 8),
            _FedBanner(_subjectError!, tone: _BannerTone.error),
          ],
          if (_subjectNotice != null) ...<Widget>[
            const SizedBox(height: 8),
            _FedBanner(_subjectNotice!),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-onglet « Saisie des notes » — FederisGradeSheetTab.tsx
// ─────────────────────────────────────────────────────────────────────────────

class _GradesSheetTab extends StatefulWidget {
  const _GradesSheetTab({
    super.key,
    required this.repo,
    required this.examId,
    required this.canWrite,
    required this.onManageSubjects,
  });

  final PatronatRepository repo;
  final String examId;
  final bool canWrite;
  final VoidCallback onManageSubjects;

  @override
  State<_GradesSheetTab> createState() => _GradesSheetTabState();
}

class _GradesSheetTabState extends State<_GradesSheetTab> {
  static const int _pageSize = 25;

  _SheetData? _data;
  final Map<String, Map<String, _GCell>> _cells =
      <String, Map<String, _GCell>>{};
  final Set<String> _dirty = <String>{};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _notice;
  bool _confirmSubmit = false;
  bool _anonymous = false;
  String _search = '';
  int _page = 0;
  final Map<String, TextEditingController> _ctrls =
      <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _rebuildControllers() {
    final List<TextEditingController> old = _ctrls.values.toList();
    _ctrls.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final TextEditingController c in old) {
        c.dispose();
      }
    });
  }

  bool get _isPrimary => _data?.exam.isPrimary ?? false;
  bool get _useSimpleAverage {
    final _SheetRules? rules = _data?.rules;
    if (rules != null && rules.averageModel.isNotEmpty) {
      return rules.averageModel == 'simple';
    }
    return _isPrimary;
  }

  double get _passMark => _data?.rules?.passMark ?? 10;
  bool get _editable => widget.canWrite && (_data?.session.editable ?? false);

  Map<String, _GCell> _rowOf(String candidateId) =>
      _cells[candidateId] ?? <String, _GCell>{};

  _GCell _cellOf(String candidateId, String subjectId) =>
      _rowOf(candidateId)[subjectId] ?? _GCell();

  void _setCell(String candidateId, String subjectId, _GCell cell) {
    final Map<String, _GCell> row =
        Map<String, _GCell>.from(_rowOf(candidateId));
    row[subjectId] = cell;
    setState(() {
      _cells[candidateId] = row;
      _dirty.add('$candidateId|$subjectId');
    });
  }

  /// handleScore web — clamp 0..maxScore (le patch partiel conserve cm/cp).
  void _handleScore(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    if (raw.isEmpty) {
      final _GCell current = _cellOf(c.id, s.id);
      _setCell(c.id, s.id, _GCell(score: null, isAbsent: false,
          cm: current.cm, cp: current.cp));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double clamped = value.clamp(0.0, s.maxScore);
    _setCell(c.id, s.id, _GCell(score: clamped, isAbsent: false));
    if (clamped != value) ctrl.text = _fmtNumPlain(clamped);
  }

  /// handleCm web — CM (/18), CP réservé aux CM ≥ note minimale.
  void _handleCm(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    if (raw.isEmpty) {
      _setCell(c.id, s.id,
          _GCell(score: null, isAbsent: false, cm: null, cp: null));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double cm = value.clamp(0.0, _kCepCmMax);
    final double minRequise = s.passingScore;
    final double existingCp = _cellOf(c.id, s.id).cp ?? 0;
    final double cp = cm >= minRequise
        ? existingCp.clamp(0.0, _kCepCpMax)
        : 0;
    _setCell(
      c.id,
      s.id,
      _GCell(score: _round2(cm + cp), isAbsent: false, cm: cm, cp: cp),
    );
    if (cm != value) ctrl.text = _fmtNumPlain(cm);
  }

  /// handleCp web — CP (/2), n'est saisissable que si CM ≥ note minimale.
  void _handleCp(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    final _GCell cell = _cellOf(c.id, s.id);
    final double? cm = cell.cm;
    final double minRequise = s.passingScore;
    if (cm == null || cm < minRequise) return;
    if (raw.isEmpty) {
      _setCell(c.id, s.id,
          _GCell(score: cm, isAbsent: false, cm: cm, cp: 0));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double cp = value.clamp(0.0, _kCepCpMax);
    _setCell(
      c.id,
      s.id,
      _GCell(score: _round2(cm + cp), isAbsent: false, cm: cm, cp: cp),
    );
    if (cp != value) ctrl.text = _fmtNumPlain(cp);
  }

  void _toggleAbsent(String candidateId, String subjectId) {
    final _GCell current = _cellOf(candidateId, subjectId);
    _setCell(candidateId, subjectId, _GCell(
      score: current.score,
      isAbsent: !current.isAbsent,
      cm: current.cm,
      cp: current.cp,
    ));
  }

  TextEditingController _ctrl(String key, String initial) {
    return _ctrls.putIfAbsent(key, () => TextEditingController(text: initial));
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final Map<String, dynamic>? raw = await widget.repo.gradeSheet(widget.examId);
    final _SheetData? sheet = _parseSheet(raw);
    final Map<String, Map<String, _GCell>> next =
        <String, Map<String, _GCell>>{};
    if (sheet != null) {
      final bool isCep = sheet.exam.isPrimary;
      for (final _GCandidate c in sheet.candidates) {
        final Map<String, _GCell> row = <String, _GCell>{};
        c.scores.forEach((String subjectId, _GCell cell) {
          row[subjectId] = isCep ? _withCepDetail(cell) : cell;
        });
        next[c.id] = row;
      }
    }
    if (!mounted) return;
    setState(() {
      _data = sheet;
      _cells
        ..clear()
        ..addAll(next);
      _dirty.clear();
      _error = sheet == null
          ? 'Impossible de charger la grille de saisie.'
          : null;
      _loading = false;
      _confirmSubmit = false;
    });
    _rebuildControllers();
  }

  /// save web — bulkGrades des cellules modifiées.
  Future<bool> _save() async {
    if (_dirty.isEmpty) return true;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final List<Map<String, dynamic>> grades = <Map<String, dynamic>>[
        for (final String key in _dirty)
          _gradePayload(key),
      ];
      await widget.repo.bulkGrades(widget.examId, <String, dynamic>{
        'grades': grades,
      });
      await _load();
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Enregistrement impossible.');
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, dynamic> _gradePayload(String key) {
    final List<String> parts = key.split('|');
    final String candidateId = parts[0];
    final String subjectId = parts[1];
    final _GCell cell = _cellOf(candidateId, subjectId);
    // CEP : CM + CP transmis au backend (note /20 = somme).
    if (_isPrimary && !cell.isAbsent && cell.cm != null) {
      return <String, dynamic>{
        'candidateId': candidateId,
        'subjectId': subjectId,
        'cm': cell.cm,
        'cp': cell.cp ?? 0,
        'score': _round2(cell.cm! + (cell.cp ?? 0)),
        'isAbsent': false,
      };
    }
    return <String, dynamic>{
      'candidateId': candidateId,
      'subjectId': subjectId,
      'score': cell.isAbsent ? 0 : cell.score,
      'isAbsent': cell.isAbsent,
    };
  }

  /// submit web — sauvegarde d'abord puis verrouillage de la session.
  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_dirty.isNotEmpty) {
        final bool saved = await _save();
        if (!saved) return;
      }
      await widget.repo.submitGrades(widget.examId, <String, dynamic>{});
      if (!mounted) return;
      setState(() {
        _notice = 'Saisie soumise.';
        _confirmSubmit = false;
      });
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'Soumission impossible.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reopen() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repo.reopenGrades(widget.examId);
      if (!mounted) return;
      setState(() => _notice = 'Session rouverte.');
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'Réouverture impossible.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<_GCandidate> get _filtered {
    final List<_GCandidate> candidates = _data?.candidates ?? const <_GCandidate>[];
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return candidates;
    return candidates.where((_GCandidate c) {
      final String name = c.fullName.toLowerCase();
      final bool cellHit = (_data?.subjects ?? const <_GSubject>[]).any(
          (_GSubject s) {
        final _GCell cell = _cellOf(c.id, s.id);
        return cell.isAbsent || (cell.score?.toString() ?? '').contains(q);
      });
      return name.contains(q) ||
          c.matricule.toLowerCase().contains(q) ||
          (c.anonymatCode ?? '').toLowerCase().contains(q) ||
          (c.tableNumber ?? '').contains(q) ||
          c.school.toLowerCase().contains(q) ||
          cellHit;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final _SheetData? data = _data;
    if (_loading && data == null) {
      return _FedLoading('Chargement de la grille…');
    }
    if (_error != null && data == null) {
      return _FedBanner(_error!, tone: _BannerTone.error);
    }
    if (data == null) return const SizedBox.shrink();

    if (data.subjects.isEmpty) {
      return _FedCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        child: Column(
          children: <Widget>[
            const Text('Aucune matière pour cet examen',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF334155))),
            const SizedBox(height: 8),
            const Text(
              "Définissez d'abord les épreuves (matières, coefficients, barèmes) — initialisez le jeu officiel du type d'examen ou ajoutez vos matières manuellement.",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: _kSlate500, height: 1.4),
            ),
            if (widget.canWrite) ...<Widget>[
              const SizedBox(height: 14),
              _FedButton(
                label: 'Gérer les matières et coefficients',
                onPressed: widget.onManageSubjects,
              ),
            ],
          ],
        ),
      );
    }

    final bool isPrimary = _isPrimary;
    final double fillPct = data.filling.totalCells > 0
        ? ((data.filling.gradedCells / data.filling.totalCells) * 100)
            .roundToDouble()
        : 0;
    final List<_GCandidate> filtered = _filtered;
    final int totalPages = (filtered.length / _pageSize).ceil().clamp(1, 1 << 30);
    final int safePage = _page.clamp(0, totalPages - 1);
    final int start = safePage * _pageSize;
    final List<_GCandidate> pageRows = filtered
        .skip(start)
        .take(_pageSize)
        .toList();
    final Map<String, _GComputed> computed = <String, _GComputed>{};
    for (final _GCandidate c in data.candidates) {
      computed[c.id] =
          _computeTotals(_rowOf(c.id), data.subjects, _useSimpleAverage);
    }
    final Map<String, int> ranks = _denseRanks(<(String, double?)>[
      for (final _GCandidate c in data.candidates)
        (c.id, computed[c.id]?.finalAverage),
    ]);
    final List<_GSubject> unprepared =
        data.subjects.where((_GSubject s) => !s.epreuvePrepared).toList();
    final List<_GSubject> manual = data.subjects
        .where((_GSubject s) => s.epreuvePrepared && s.preparedSource == 'manual')
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Bannière modèle (primaire / secondaire) + statistiques ────
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _FedLabel('Modèle de saisie'),
              Text(
                isPrimary
                    ? 'Tableau du primaire — CM /18 + CP /2 (perfectionnement) = note /20, sans coefficient (CEP)'
                    : 'Tableau du secondaire — notes /20 avec coefficients (BEPC / BAC / CAP)',
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: _kNavy),
              ),
              const SizedBox(height: 4),
              Text(
                _useSimpleAverage
                    ? "Moyenne retenue = SIMPLE : Σ notes / nb matières évaluées · Seuil d'admission : ${_fmtNumPlain(_passMark)}/20"
                    : 'Moyenne retenue = PONDÉRÉE : Σ(Note × Coefficient) / Σ(Coefficients) · Seuil d\'admission : ${_fmtNumPlain(_passMark)}/20 · Les absents sont exclus'
                    '${data.rules?.averageModelCustom == true ? ' · modèle personnalisé (Paramètres → Règles de calcul)' : ''}',
                style: const TextStyle(
                    fontSize: 10.5, color: _kSlate500, height: 1.4),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  _FedStatBox(label: 'Remplissage', value: '${fillPct.round()}%'),
                  const SizedBox(width: 8),
                  _FedStatBox(
                      label: 'Notes saisies',
                      value: '${data.filling.gradedCells}/${data.filling.totalCells}'),
                  const SizedBox(width: 8),
                  _FedStatBox(
                      label: 'Absents',
                      value: '${data.filling.absentCells}',
                      color: const Color(0xFFB45309),
                      bg: const Color(0xFFFFFBEB),
                      border: const Color(0xFFFDE68A)),
                  const SizedBox(width: 8),
                  _FedStatBox(
                      label: 'Dossiers complets',
                      value: '${data.filling.fullyGraded}',
                      color: const Color(0xFF047857),
                      bg: const Color(0xFFECFDF5),
                      border: const Color(0xFFA7F3D0)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Verrous ─────────────────────────────────────────────────────
        if (data.session.locked)
          _FedBanner(
            'Résultats publiés — la saisie des notes est définitivement verrouillée (lecture seule).',
            tone: _BannerTone.error,
          ),
        if (!data.session.locked && data.session.allSubmitted)
          _FedBanner(
            'Saisie soumise (${data.session.submittedCount} notes verrouillées) — modifiable après réouverture.',
            tone: _BannerTone.warn,
            trailing: widget.canWrite
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _FedButton(
                      label: 'Rouvrir la saisie',
                      gold: true,
                      busy: _saving,
                      onPressed: _reopen,
                    ),
                  )
                : null,
          ),
        // ── Règle épreuve préparée — matières verrouillées ──────────────
        if (unprepared.isNotEmpty || manual.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          _FedCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (unprepared.isNotEmpty) ...<Widget>[
                  Text(
                    'Règle « épreuve préparée » — la saisie est verrouillée pour ${unprepared.length} matière(s) :',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF92400E)),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final _GSubject s in unprepared)
                        _FedChip('${s.name} — verrouillée',
                            bg: Colors.white, fg: const Color(0xFFB45309)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    "Préparez l'épreuve dans le module « Épreuves et documents », ou marquez-la comme déjà préparée (épreuve produite hors application) pour débloquer la saisie.",
                    style: TextStyle(
                        fontSize: 10.5, color: Color(0xFFB45309), height: 1.4),
                  ),
                ],
                if (manual.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    'Marquées « déjà préparées » (hors application) : ${manual.map((_GSubject s) => s.name).join(', ')}',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB45309)),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        // ── Barre d'actions ─────────────────────────────────────────────
        _FedCard(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            children: <Widget>[
              _FedSearchField(
                hint:
                    'Rechercher (nom, matricule, anonymat, n° de table, école, note…)',
                onChanged: (String v) => setState(() {
                  _search = v;
                  _page = 0;
                }),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _anonymous = !_anonymous),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: _anonymous
                            ? const Color(0xFFF59E0B)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: _anonymous
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        (_anonymous ? 'Mode anonyme actif' : 'Mode anonyme')
                            .toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: _anonymous ? Colors.white : _kSlate600,
                        ),
                      ),
                    ),
                  ),
                  if (widget.canWrite && _editable) ...<Widget>[
                    _FedButton(
                      label: _dirty.isEmpty
                          ? 'Enregistrer'
                          : 'Enregistrer (${_dirty.length})',
                      busy: _saving,
                      onPressed: _dirty.isEmpty ? null : _save,
                    ),
                    _FedButton(
                      label: 'Soumettre la saisie',
                      gold: true,
                      busy: _saving,
                      onPressed: data.filling.gradedCells == 0
                          ? null
                          : () => setState(() => _confirmSubmit = true),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        // ── Confirmation de soumission (inline — comme le web) ──────────
        if (_confirmSubmit) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              border: Border.all(color: const Color(0xFFFCD34D), width: 2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Soumettre la saisie des notes ?',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF92400E))),
                const SizedBox(height: 6),
                const Text(
                  'Toutes les notes enregistrées seront verrouillées (statut SOUMIS). Toute modification exigera une réouverture de la session. Les résultats déjà publiés ne peuvent plus être modifiés.',
                  style: TextStyle(
                      fontSize: 11,
                      color: Color(0xFFB45309),
                      height: 1.45),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _FedButton(
                      label: 'Confirmer la soumission',
                      gold: true,
                      busy: _saving,
                      onPressed: _submit,
                    ),
                    _FedOutlineButton(
                      label: 'Annuler',
                      onPressed: () =>
                          setState(() => _confirmSubmit = false),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(_error!, tone: _BannerTone.error),
        ],
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(_notice!),
        ],
        const SizedBox(height: 12),
        // ── Grille de saisie ────────────────────────────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _FedSectionTitle(
                        'Saisie des notes — ${data.exam.code}',
                        subtitle:
                            '${data.candidates.length} candidat(s) × ${data.subjects.length} matière(s)',
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: <Widget>[
                    _FedOutlineButton(
                      label: 'Précédent',
                      onPressed: safePage == 0
                          ? null
                          : () => setState(() => _page = safePage - 1),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Page ${safePage + 1} / $totalPages',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: _kSlate500),
                    ),
                    const SizedBox(width: 8),
                    _FedOutlineButton(
                      label: 'Suivant',
                      onPressed: safePage >= totalPages - 1
                          ? null
                          : () => setState(() => _page = safePage + 1),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _sheetGrid(pageRows, isPrimary, computed, ranks, start),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _useSimpleAverage
                          ? 'A = absent (exclu du total) · Moyenne retenue = Σ notes / matières évaluées · Seuil : ${_fmtNumPlain(_passMark)}/20 · Rangs ex æquo sur l\'ensemble de l\'examen'
                          : 'A = absent (exclu des totaux) · Moyenne retenue = Σ(Note × Coefficient) / Σ(Coefficients) · Seuil : ${_fmtNumPlain(_passMark)}/20 · Rangs ex æquo sur l\'ensemble de l\'examen',
                      style: const TextStyle(
                          fontSize: 10, color: _kSlate400, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${filtered.length} candidat(s) affiché(s) · page ${safePage + 1}/$totalPages',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Grille (bandeau horizontal à largeurs fixes — miroir du <table> web) ─

  static const double _wName = 190;
  static const double _wSexe = 40;
  static const double _wSchool = 120;
  static const double _wCenter = 110;
  static const double _wCm = 52;
  static const double _wCp = 48;
  static const double _wNote = 84;
  static const double _wScore = 92;
  static const double _wTotal = 64;
  static const double _wCoef = 58;
  static const double _wNoteCoef = 84;
  static const double _wMoy = 84;
  static const double _wRank = 52;
  static const double _wAppr = 96;

  Widget _headCell(double w, String label,
      {Color color = _kSlate400, double fontSize = 8.5}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
      alignment: Alignment.center,
      child: Text(
        label.toUpperCase(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: color),
      ),
    );
  }

  Widget _cell(double w, Widget child, {Color? bg}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg),
      child: child,
    );
  }

  Widget _gridWrap({required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }

  Widget _sheetGrid(
    List<_GCandidate> pageRows,
    bool isPrimary,
    Map<String, _GComputed> computed,
    Map<String, int> ranks,
    int startIndex,
  ) {
    final List<_GSubject> subjects = _data?.subjects ?? const <_GSubject>[];
    final double groupW = _wCm + _wCp + _wNote;
    final List<Widget> headerCells = <Widget>[
      _headCell(_wName, 'Candidat'),
      _headCell(_wSexe, 'Sexe'),
      _headCell(_wSchool, 'École de provenance'),
      _headCell(_wCenter, 'Centre · Salle · Table'),
      for (final _GSubject s in subjects)
        Container(
          width: isPrimary ? groupW : _wScore,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            color: !s.epreuvePrepared
                ? const Color(0xFFFFFBEB).withValues(alpha: 0.7)
                : null,
            border: Border(
                left: BorderSide(color: const Color(0xFFE2E8F0)
                    .withValues(alpha: 0.7))),
          ),
          alignment: Alignment.center,
          child: Column(
            children: <Widget>[
              Text(
                '${s.code}'
                '${!s.epreuvePrepared ? ' · verrouillée' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                  color: s.epreuvePrepared
                      ? _kNavy
                      : const Color(0xFFB45309),
                ),
              ),
              Text(
                isPrimary
                    ? 'min. ${_fmtNumPlain(s.passingScore)}'
                    : '/${_fmtNumPlain(s.maxScore)} · coef ${_fmtNumPlain(s.coefficient)}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w700,
                    color: _kSlate400),
              ),
            ],
          ),
        ),
      _headCell(_wTotal, 'Total'),
      if (!isPrimary) ...<Widget>[
        _headCell(_wCoef, 'Σ coef'),
        _headCell(_wNoteCoef, 'Σ note×coef'),
      ],
      _headCell(_wMoy, 'Moyenne', color: _kNavy),
      _headCell(_wRank, 'Rang'),
      _headCell(
        _wAppr,
        isPrimary
            ? 'Seuil ${_fmtNumPlain(_passMark)}/20'
            : 'Appréciation',
      ),
    ];

    final List<Widget> children = <Widget>[
      Container(
        color: const Color(0xFFF7F9FC),
        child: Row(children: headerCells),
      ),
      if (isPrimary)
        Container(
          color: const Color(0xFFF0F4FA),
          child: Row(<Widget>[
            _headCell(_wName, ''),
            _headCell(_wSexe, ''),
            _headCell(_wSchool, ''),
            _headCell(_wCenter, ''),
            for (final _GSubject s in subjects) ...<Widget>[
              _headCell(_wCm, 'CM /18', color: _kNavy, fontSize: 7.5),
              _headCell(_wCp, 'CP /2', color: const Color(0xFFB45309), fontSize: 7.5),
              _headCell(_wNote, 'Note /20', color: const Color(0xFF047857), fontSize: 7.5),
            ],
            _headCell(_wTotal, ''),
            _headCell(_wMoy, ''),
            _headCell(_wRank, ''),
            _headCell(_wAppr, ''),
          ]),
        ),
      if (pageRows.isEmpty)
        SizedBox(
          width: isPrimary
              ? _wName + _wSexe + _wSchool + _wCenter + subjects.length * groupW + _wTotal + _wMoy + _wRank + _wAppr
              : _wName + _wSexe + _wSchool + _wCenter + subjects.length * _wScore + _wTotal + _wCoef + _wNoteCoef + _wMoy + _wRank + _wAppr,
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text('Aucun candidat ne correspond à la recherche.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kSlate400)),
          ),
        ),
      for (int i = 0; i < pageRows.length; i++)
        _sheetDataRow(pageRows[i], i, isPrimary, subjects, computed, ranks,
            startIndex + i),
    ];
    return _gridWrap(children: children);
  }

  Widget _absButton(_GCandidate c, _GSubject s, {bool compact = false}) {
    final _GCell cell = _cellOf(c.id, s.id);
    final bool absent = cell.isAbsent;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: _editable && s.epreuvePrepared
          ? () => _toggleAbsent(c.id, s.id)
          : null,
      child: Container(
        width: compact ? 20 : 24,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: absent ? const Color(0xFFEF4444) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          'A',
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w900,
            color: absent ? Colors.white : _kSlate400,
          ),
        ),
      ),
    );
  }

  Widget _sheetDataRow(
    _GCandidate c,
    int idx,
    bool isPrimary,
    List<_GSubject> subjects,
    Map<String, _GComputed> computed,
    Map<String, int> ranks,
    int displayIndex,
  ) {
    final (String, String) names = _candidateDisplayName(c, _anonymous);
    final Color zebra = idx % 2 == 1 ? const Color(0xFFF8FAFC) : Colors.white;
    final _GComputed? comp = computed[c.id];
    final int? rank = ranks[c.id];
    final List<Widget> cells = <Widget>[
      _cell(
        _wName,
        Row(
          children: <Widget>[
            Text('$displayIndex',
                style: const TextStyle(
                    fontSize: 8.5, fontWeight: FontWeight.w800, color: _kSlate400)),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    names.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      fontFamily: _anonymous ? 'monospace' : null,
                      color: _anonymous
                          ? const Color(0xFFB45309)
                          : _kNavy,
                    ),
                  ),
                  Text(
                    names.$2.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate400),
                  ),
                ],
              ),
            ),
          ],
        ),
        bg: zebra,
      ),
      _cell(_wSexe, Text(_genderShort(c.gender),
          style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w800, color: _kSlate500)),
          bg: zebra),
      _cell(
        _wSchool,
        Text(c.school,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w600, color: _kSlate600)),
        bg: zebra,
      ),
      _cell(
        _wCenter,
        Text(
          '${c.centerCode ?? '—'} · ${c.roomCode ?? '—'} · ${c.tableNumber ?? '—'}',
          style: const TextStyle(
              fontSize: 8.5, fontWeight: FontWeight.w800, color: _kSlate500),
        ),
        bg: zebra,
      ),
    ];

    for (final _GSubject s in subjects) {
      final _GCell cell = _cellOf(c.id, s.id);
      final bool absent = cell.isAbsent;
      final bool subjectLocked = !s.epreuvePrepared;
      final Color cellBg = absent
          ? const Color(0xFFFEF2F2).withValues(alpha: 0.6)
          : subjectLocked
              ? const Color(0xFFFFFBEB).withValues(alpha: 0.4)
              : zebra;
      if (isPrimary) {
        final double? cm = absent ? null : cell.cm;
        final double? cp = absent ? null : cell.cp;
        final double? note = _cepNote(cell);
        final double minRequise = s.passingScore;
        final bool cpEnabled =
            !absent && !subjectLocked && cm != null && cm >= minRequise;
        cells.addAll(<Widget>[
          _cell(_wCm, _numInput(
            key: '${c.id}|${s.id}-cm',
            initial: cm == null ? '' : _fmtNumPlain(cm),
            enabled: _editable && !absent && !subjectLocked,
            maxScore: _kCepCmMax,
            errorBg: absent,
            locked: subjectLocked && !absent,
            ok: cm != null && cm >= minRequise,
            onChanged: (String raw) => _handleCm(c, s, raw,
                _ctrl('${c.id}|${s.id}-cm', '')),
          ), bg: cellBg),
          _cell(_wCp, _numInput(
            key: '${c.id}|${s.id}-cp',
            initial: cp == null ? '' : _fmtNumPlain(cp),
            enabled: _editable && cpEnabled,
            maxScore: _kCepCpMax,
            errorBg: absent,
            locked: !cpEnabled,
            ok: cpEnabled,
            gold: true,
            onChanged: (String raw) => _handleCp(c, s, raw,
                _ctrl('${c.id}|${s.id}-cp', '')),
          ), bg: cellBg),
          _cell(
            _wNote,
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  decoration: BoxDecoration(
                    color: absent
                        ? const Color(0xFFFEF2F2)
                        : note != null
                            ? (note >= s.maxScore / 2
                                ? const Color(0xFFD1FAE5)
                                : const Color(0xFFFEE2E2))
                            : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    absent
                        ? 'ABS'
                        : note != null
                            ? _fmtNumPlain(note)
                            : '—',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: absent
                          ? const Color(0xFFF87171)
                          : note != null
                              ? (note >= s.maxScore / 2
                                  ? const Color(0xFF166534)
                                  : const Color(0xFFB91C1C))
                              : _kSlate400,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _absButton(c, s),
              ],
            ),
            bg: cellBg,
          ),
        ]);
      } else {
        final double? score = absent ? null : cell.score;
        cells.add(_cell(
          _wScore,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 62,
                child: _numInput(
                  key: '${c.id}|${s.id}',
                  initial: score == null ? '' : _fmtNumPlain(score),
                  enabled: _editable && !absent && !subjectLocked,
                  maxScore: s.maxScore,
                  errorBg: absent,
                  locked: (subjectLocked || !_editable) && !absent,
                  ok: score != null && score >= s.maxScore / 2,
                  onChanged: (String raw) =>
                      _handleScore(c, s, raw, _ctrl('${c.id}|${s.id}', '')),
                ),
              ),
              const SizedBox(width: 4),
              _absButton(c, s),
            ],
          ),
          bg: cellBg,
        ));
      }
    }

    final double? avg = comp?.finalAverage;
    cells.addAll(<Widget>[
      _cell(_wTotal, Text(
        comp != null && comp.nbEval > 0 ? _fmtNumPlain(comp.total) : '—',
        style: const TextStyle(
            fontSize: 11, fontWeight: FontWeight.w800, color: _kSlate600),
      ), bg: zebra),
      if (!isPrimary) ...<Widget>[
        _cell(_wCoef, Text(
          comp != null && comp.nbEval > 0 ? _fmtNumPlain(comp.totalCoef) : '—',
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
        ), bg: zebra),
        _cell(_wNoteCoef, Text(
          comp != null && comp.nbEval > 0
              ? _fmtNumPlain(comp.totalNotesCoef)
              : '—',
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF047857)),
        ), bg: zebra),
      ],
      _cell(
        _wMoy,
        avg != null
            ? Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(
                  color: avg >= _passMark
                      ? const Color(0xFFD1FAE5)
                      : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  avg.toStringAsFixed(2).replaceFirst('.', ','),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: avg >= _passMark
                        ? const Color(0xFF166534)
                        : const Color(0xFFB91C1C),
                  ),
                ),
              )
            : const Text('—',
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w800, color: _kSlate400)),
        bg: zebra,
      ),
      _cell(_wRank, Text(rank != null ? '${rank}e' : '—',
          style: const TextStyle(
              fontSize: 11, fontWeight: FontWeight.w800, color: _kSlate600)),
          bg: zebra),
      _cell(
        _wAppr,
        isPrimary
            ? (avg != null
                ? Text(
                    avg >= _passMark ? 'OUI' : 'NON',
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        color: avg >= _passMark
                            ? const Color(0xFF047857)
                            : const Color(0xFFDC2626)),
                  )
                : const Text('—',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: _kSlate400)))
            : Text(_appreciationFor(avg),
                style: const TextStyle(
                    fontSize: 9.5, fontWeight: FontWeight.w700, color: _kSlate500)),
        bg: zebra,
      ),
    ]);
    return Row(cells);
  }

  /// Champ numérique dense d'une cellule (clavier décimal — notes /20).
  Widget _numInput({
    required String key,
    required String initial,
    required bool enabled,
    required double maxScore,
    required ValueChanged<String> onChanged,
    bool errorBg = false,
    bool locked = false,
    bool ok = false,
    bool gold = false,
  }) {
    final TextEditingController ctrl = _ctrl(key, initial);
    Color border = const Color(0xFFE2E8F0);
    Color fill = Colors.white;
    Color fg = const Color(0xFF1E293B);
    if (errorBg) {
      border = const Color(0xFFFECACA);
      fill = const Color(0xFFFEF2F2);
      fg = const Color(0xFFF87171);
    } else if (locked) {
      border = const Color(0xFFFDE68A);
      fill = const Color(0xFFFFFBEB).withValues(alpha: 0.6);
      fg = _kSlate400;
    } else if (ok) {
      border = const Color(0xFFA7F3D0);
      fill = gold
          ? const Color(0xFFFFFBEB).withValues(alpha: 0.7)
          : const Color(0xFFECFDF5);
      fg = gold ? const Color(0xFF92400E) : const Color(0xFF166534);
    } else if (gold) {
      border = const Color(0xFFFDE68A);
      fill = const Color(0xFFF8FAFC);
      fg = _kSlate400;
    }
    return TextField(
      controller: ctrl,
      enabled: enabled,
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true, signed: false),
      textAlign: TextAlign.center,
      textAlignVertical: TextAlignVertical.center,
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg),
      onChanged: (String raw) {
        if (!enabled) return;
        onChanged(raw);
      },
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: fill,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: border),
        ),
      ),
    );
  }
}

class _FedLabel extends StatelessWidget {
  const _FedLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: _kSlate400,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-onglet « Registre des notes » — FederisGradeRegistryTab.tsx
// ─────────────────────────────────────────────────────────────────────────────

class _GradesRegistryTab extends StatefulWidget {
  const _GradesRegistryTab({
    super.key,
    required this.repo,
    required this.examId,
  });

  final PatronatRepository repo;
  final String examId;

  @override
  State<_GradesRegistryTab> createState() => _GradesRegistryTabState();
}

class _GradesRegistryTabState extends State<_GradesRegistryTab> {
  static const int _pageSize = 30;
  static const double _wName = 190;
  static const double _wSubject = 64;
  static const double _wTotal = 64;
  static const double _wMoy = 88;
  static const double _wMention = 104;
  static const double _wDecision = 104;

  bool _loading = true;
  String? _error;
  List<RegistryRow> _rows = <RegistryRow>[];
  List<ExamSubject> _subjects = <ExamSubject>[];
  bool _anonymous = false;
  String _search = '';
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.gradeRegistry(widget.examId),
      widget.repo.examSubjects(widget.examId),
    ]);
    if (!mounted) return;
    setState(() {
      _rows = out[0] as List<RegistryRow>;
      _subjects = out[1] as List<ExamSubject>;
      _error = null;
      _loading = false;
    });
  }

  List<RegistryRow> get _filtered {
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return _rows.where((RegistryRow r) {
      return r.fullName.toLowerCase().contains(q) ||
          (r.tableNumber ?? '').contains(q) ||
          r.candidateId.toLowerCase().contains(q);
    }).toList();
  }

  // Récapitulatif de l'évaluation (calculé localement — miroir des stats web).
  int get _composed => _rows
      .where((RegistryRow r) => r.grades.values.any((num? v) => v != null))
      .length;
  int get _passed => _rows.where((RegistryRow r) => r.passed).length;
  double? get _successRate =>
      _composed > 0 ? (_passed / _composed) * 100 : null;
  double? get _generalAverage {
    final List<double> avgs = <double>[
      for (final RegistryRow r in _rows)
        if (r.average > 0) r.average,
    ];
    if (avgs.isEmpty) return null;
    return _round2(avgs.reduce((double a, double b) => a + b) / avgs.length);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _FedLoading('Chargement du registre…');
    if (_error != null) return _FedBanner(_error!, tone: _BannerTone.error);
    if (_subjects.isEmpty) {
      return _FedEmpty(
        message: 'Aucune matière définie pour cet examen',
        sub:
            'Le registre des notes sera disponible après la définition des épreuves et la saisie des notes.',
        icon: Icons.grade_outlined,
      );
    }

    final List<RegistryRow> filtered = _filtered;
    final int totalPages = (filtered.length / _pageSize).ceil().clamp(1, 1 << 30);
    final int safePage = _page.clamp(0, totalPages - 1);
    final List<RegistryRow> pageRows =
        filtered.skip(safePage * _pageSize).take(_pageSize).toList();
    final double wTotal = _wName + _subjects.length * _wSubject + _wTotal + _wMoy + _wMention + _wDecision;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Récapitulatif de l'évaluation ───────────────────────────────
        SizedBox(
          height: 84,
          child: Row(
            children: <Widget>[
              _FedStatBox(label: 'Inscrits', value: '${_rows.length}'),
              const SizedBox(width: 8),
              _FedStatBox(label: 'Ayant composé', value: '$_composed'),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Seuil ≥ 10',
                  value: '$_passed',
                  color: const Color(0xFF047857)),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Sous le seuil',
                  value: '${_composed - _passed}',
                  color: const Color(0xFFDC2626)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 84,
          child: Row(
            children: <Widget>[
              _FedStatBox(
                  label: 'Taux de réussite',
                  value: _fmtPct(_successRate),
                  color: kFederisGold600),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Moyenne générale',
                  value: _fmtNote(_generalAverage)),
              const SizedBox(width: 8),
              const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Barre du registre ───────────────────────────────────────────
        _FedCard(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _FedSectionTitle(
                'Registre des notes',
                subtitle:
                    'Recherche par nom, numéro de table ou identifiant.',
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _FedSearchField(
                      hint: 'Rechercher (nom, matricule, anonymat, centre…)',
                      onChanged: (String v) => setState(() {
                        _search = v;
                        _page = 0;
                      }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _anonymous = !_anonymous),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: _anonymous
                            ? const Color(0xFFF59E0B)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: _anonymous
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        (_anonymous ? 'Anonymat affiché' : 'Afficher les anonymats')
                            .toUpperCase(),
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: _anonymous ? Colors.white : _kSlate600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Registre — lecture seule ────────────────────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      color: const Color(0xFFF7F9FC),
                      child: Row(<Widget>[
                        _regHead(_wName, 'Candidat'),
                        for (final ExamSubject s in _subjects)
                          Container(
                            width: _wSubject,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 8),
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                                border: Border(
                                    left: BorderSide(
                                        color: Color(0xFFE2E8F0)))),
                            child: Column(
                              children: <Widget>[
                                Text(
                                  (s.name).toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 8,
                                      fontWeight: FontWeight.w800,
                                      color: _kNavy),
                                ),
                                Text(
                                  '/${_fmtNumPlain(s.maxScore)}'
                                  '${s.coefficient != 1 ? ' · c${_fmtNumPlain(s.coefficient)}' : ''}',
                                  style: const TextStyle(
                                      fontSize: 7.5,
                                      fontWeight: FontWeight.w700,
                                      color: _kSlate400),
                                ),
                              ],
                            ),
                          ),
                        _regHead(_wTotal, 'Total'),
                        _regHead(_wMoy, 'Moyenne', color: _kNavy),
                        _regHead(_wMention, 'Mention'),
                        _regHead(_wDecision, 'Décision*'),
                      ]),
                    ),
                    if (pageRows.isEmpty)
                      SizedBox(
                        width: wTotal,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Text(
                              'Aucun candidat ne correspond à la recherche.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _kSlate400)),
                        ),
                      ),
                    for (int i = 0; i < pageRows.length; i++)
                      _regRow(pageRows[i], i),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      '*Décision provisoire au seuil de 10/20 — la décision officielle relève du jury (module Délibérations). Appréciations : Très Bien · Bien · Assez Bien · Passable · Insuffisant · Faible.',
                      style: TextStyle(
                          fontSize: 10, color: _kSlate400, height: 1.4),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        _FedOutlineButton(
                          label: 'Précédent',
                          onPressed: safePage == 0
                              ? null
                              : () => setState(() => _page = safePage - 1),
                        ),
                        const SizedBox(width: 8),
                        Text('Page ${safePage + 1} / $totalPages',
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _kSlate500)),
                        const SizedBox(width: 8),
                        _FedOutlineButton(
                          label: 'Suivant',
                          onPressed: safePage >= totalPages - 1
                              ? null
                              : () => setState(() => _page = safePage + 1),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _regHead(double w, String label, {Color color = _kSlate400}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
      alignment: Alignment.center,
      child: Text(label.toUpperCase(),
          style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
              color: color)),
    );
  }

  Widget _regRow(RegistryRow r, int idx) {
    final Color zebra = idx % 2 == 1 ? const Color(0xFFF8FAFC) : Colors.white;
    final String main = _anonymous
        ? (r.tableNumber ?? r.candidateId)
        : r.fullName;
    final String sub = _anonymous
        ? 'Identité masquée'
        : (r.tableNumber != null ? 'table ${r.tableNumber}' : r.candidateId);
    return Row(<Widget>[
      Container(
        width: _wName,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(color: zebra),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(main,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    fontFamily: _anonymous ? 'monospace' : null,
                    color: _anonymous
                        ? const Color(0xFFB45309)
                        : _kNavy)),
            Text(sub.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w800,
                    color: _kSlate400)),
          ],
        ),
      ),
      for (final ExamSubject s in _subjects)
        Container(
          width: _wSubject,
          padding: const EdgeInsets.symmetric(vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: zebra,
            border: const Border(
                left: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: Builder(builder: (BuildContext _) {
            final num? score = r.grades[s.id];
            return Text(
              score == null ? '—' : _fmtNote(score),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: score == null
                    ? _kSlate400
                    : score >= s.maxScore / 2
                        ? const Color(0xFF047857)
                        : const Color(0xFFDC2626),
              ),
            );
          }),
        ),
      Container(
        width: _wTotal,
        padding: const EdgeInsets.symmetric(vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: zebra,
          border: const Border(
              left: BorderSide(color: Color(0xFFE2E8F0), width: 2)),
        ),
        child: Text(r.total > 0 ? _fmtNote(r.total) : '—',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: _kSlate600)),
      ),
      Container(
        width: _wMoy,
        padding: const EdgeInsets.symmetric(vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: zebra),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: r.average >= 10
                ? const Color(0xFFD1FAE5)
                : r.average > 0
                    ? const Color(0xFFFEE2E2)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            r.average > 0 ? _fmtNote(r.average) : '—',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              color: r.average >= 10
                  ? const Color(0xFF166534)
                  : r.average > 0
                      ? const Color(0xFFB91C1C)
                      : _kSlate400,
            ),
          ),
        ),
      ),
      Container(
        width: _wMention,
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: zebra),
        child: Text(
          r.mention ?? '—',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 9, fontWeight: FontWeight.w800, color: _kSlate500),
        ),
      ),
      Container(
        width: _wDecision,
        padding: const EdgeInsets.symmetric(vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: zebra),
        child: r.average > 0 || r.passed
            ? Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: r.passed
                      ? const Color(0xFFF0FDF4)
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  r.passed ? 'Admis*' : 'Ajourné*',
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                    color: r.passed
                        ? const Color(0xFF15803D)
                        : const Color(0xFFDC2626),
                  ),
                ),
              )
            : const Text('—',
                style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: _kSlate400)),
      ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Panneau « Relevés de notes » — FederisGradeRelevesTab.tsx (partagé par les
// modules Notes et Moyennes & Délibération, comme sur le web)
// ─────────────────────────────────────────────────────────────────────────────

class _RelevesPanel extends StatefulWidget {
  const _RelevesPanel({
    super.key,
    required this.repo,
    required this.examId,
    required this.examTag,
    required this.onNeedDeliberation,
    required this.deliberationReady,
  });

  final PatronatRepository repo;
  final String examId;
  final String examTag;
  final VoidCallback? onNeedDeliberation;
  /// true/false si le parent connaît l'état de la délibération (module
  /// Délibération) — sinon chargée ici (module Notes et Moyennes).
  final bool? deliberationReady;

  @override
  State<_RelevesPanel> createState() => _RelevesPanelState();
}

class _RelevesPanelState extends State<_RelevesPanel> {
  bool _loading = true;
  String? _error;
  List<FederisReleve> _releves = <FederisReleve>[];
  String _search = '';
  bool _downloadingAll = false;
  String? _downloadingId;
  bool _dispatching = false;
  String? _dispatchError;
  String? _dispatchNotice;
  bool? _deliberationReady;

  @override
  void initState() {
    super.initState();
    _deliberationReady = widget.deliberationReady;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final List<dynamic> out = await Future.wait(<Future<dynamic>>[
      widget.repo.gradeReleves(widget.examId),
      if (widget.deliberationReady == null)
        widget.repo.deliberationBoard(widget.examId)
      else
        Future<dynamic>.value(null),
    ]);
    if (!mounted) return;
    final List<FederisReleve> releves = out[0] as List<FederisReleve>;
    bool? ready = widget.deliberationReady;
    if (ready == null) {
      final Map<String, dynamic>? board = out[1] as Map<String, dynamic>?;
      ready = board != null &&
          board['deliberation'] is Map<String, dynamic>;
    }
    setState(() {
      _releves = releves;
      _deliberationReady = ready;
      _error = null;
      _loading = false;
    });
  }

  List<FederisReleve> get _filtered {
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return _releves;
    return _releves
        .where((FederisReleve r) =>
            r.fullName.toLowerCase().contains(q) ||
            (r.matricule ?? '').toLowerCase().contains(q) ||
            r.candidateId.toLowerCase().contains(q))
        .toList()
      ..sort((FederisReleve a, FederisReleve b) =>
          b.average.compareTo(a.average));
  }

  /// Téléchargement PDF individuel (relevePdf) — ExportService.
  Future<void> _downloadOne(FederisReleve r) async {
    if (_downloadingAll || _downloadingId != null || _dispatching) return;
    setState(() => _downloadingId = r.candidateId);
    await ExportService.runWithLoader(
      context,
      'Génération du relevé PDF…',
      'Relevé PDF généré.',
      () async {
        final Uint8List? bytes =
            await widget.repo.relevePdf(widget.examId, r.candidateId);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName:
              'Releve_${widget.examTag}_${r.matricule ?? r.candidateId}.pdf',
          text: 'Relevé de notes — Academia Federis.',
        );
      },
    );
    if (mounted) setState(() => _downloadingId = null);
  }

  /// « Tous les relevés PDF » (relevesAllPdf) — ExportService.
  Future<void> _downloadAll() async {
    if (_downloadingAll || _downloadingId != null || _dispatching) return;
    setState(() => _downloadingAll = true);
    await ExportService.runWithLoader(
      context,
      'Génération de tous les relevés…',
      'Tous les relevés (${_releves.length}) générés.',
      () async {
        final Uint8List? bytes =
            await widget.repo.relevesAllPdf(widget.examId);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: 'Releves_Notes_${widget.examTag}.pdf',
          text: 'Relevés de notes — Academia Federis.',
        );
      },
    );
    if (mounted) setState(() => _downloadingAll = false);
  }

  /// Distribution des relevés aux écoles (chaque relevé part à l'école du
  /// candidat) — exige une délibération lancée (règle backend).
  Future<void> _dispatch() async {
    if (_dispatching) return;
    setState(() {
      _dispatching = true;
      _dispatchError = null;
      _dispatchNotice = null;
    });
    try {
      await widget.repo.dispatchReleves(widget.examId);
      if (!mounted) return;
      setState(() {
        _dispatchNotice = 'Relevés envoyés aux écoles.';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _dispatchError =
              "Envoi impossible — l'examen doit être délibéré.";
        });
      }
    } finally {
      if (mounted) setState(() => _dispatching = false);
    }
  }

  Future<void> _confirmDispatch() async {
    final bool ok = await _fedConfirm(
      context,
      title: 'Envoyer les relevés de notes aux écoles ?',
      message:
          "Chaque école rattachée recevra les relevés de notes des candidats qu'elle a présentés et sera notifiée immédiatement dans son espace Academia Helm.",
      details: <(String, String)>[
        ('Examen', widget.examTag),
        ('Candidats concernés', '${_releves.length}'),
      ],
      note:
          "Sont envoyés les relevés de tous les candidats délibérés — admissibles comme ajournés (y compris « Ajourné (non évalué) »). L'envoi exige que la délibération du jury ait été lancée (onglet « Délibération » de ce module). Un nouvel envoi actualise les documents déjà distribués.",
      confirmLabel: 'Envoyer aux écoles',
      gold: true,
    );
    if (ok) await _dispatch();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return _FedLoading('Chargement des relevés…');
    if (_error != null) return _FedBanner(_error!, tone: _BannerTone.error);
    if (_releves.isEmpty) {
      return _FedEmpty(
        message: 'Aucun relevé à afficher',
        sub:
            "Les relevés de notes apparaissent dès que les matières sont définies et les notes saisies (onglet « Saisie des notes »).",
        icon: Icons.description_outlined,
      );
    }
    final List<FederisReleve> filtered = _filtered;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Bannière proactive : délibération non lancée ────────────────
        if (_deliberationReady == false)
          _FedBanner(
            "La délibération du jury n'a pas encore été lancée pour cet examen — les relevés peuvent être consultés et téléchargés, mais l'envoi aux écoles exige que la délibération ait été lancée au préalable (même module).",
            tone: _BannerTone.warn,
            trailing: widget.onNeedDeliberation != null
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _FedButton(
                      label: 'Ouvrir la délibération',
                      onPressed: widget.onNeedDeliberation,
                    ),
                  )
                : null,
          ),
        const SizedBox(height: 12),
        // ── Barre d'actions ─────────────────────────────────────────────
        _FedCard(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _FedSectionTitle(
                'Relevés de notes — ${widget.examTag}',
                subtitle:
                    'Téléchargement individuel ou global, distribution aux écoles.',
              ),
              const SizedBox(height: 10),
              _FedSearchField(
                hint: 'Rechercher un candidat…',
                onChanged: (String v) => setState(() => _search = v),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _FedButton(
                    label: 'Tous les relevés PDF (${_releves.length})',
                    busy: _downloadingAll,
                    onPressed:
                        (_downloadingAll || _downloadingId != null || _dispatching)
                            ? null
                            : _downloadAll,
                  ),
                  _FedButton(
                    label: 'Dispatcher les relevés',
                    gold: true,
                    busy: _dispatching,
                    onPressed:
                        (_downloadingAll || _downloadingId != null || _dispatching)
                            ? null
                            : _confirmDispatch,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_dispatchError != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(
            _dispatchError!,
            tone: _BannerTone.error,
            trailing: widget.onNeedDeliberation != null
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _FedButton(
                      label: 'Ouvrir la délibération',
                      onPressed: widget.onNeedDeliberation,
                    ),
                  )
                : null,
          ),
        ],
        if (_dispatchNotice != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(_dispatchNotice!),
        ],
        const SizedBox(height: 12),
        // ── Liste des candidats (triée par moyenne) ─────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 12, 14, 4),
                child: Text('CANDIDATS (PAR RANG)',
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: _kSlate400)),
              ),
              if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('Aucun candidat trouvé.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kSlate400)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: SingleChildScrollView(
                    child: Column(
                      children: <Widget>[
                        for (final FederisReleve r in filtered)
                          _releveTile(r),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _releveTile(FederisReleve r) {
    final bool admis = r.passed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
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
                    Text(r.fullName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy)),
                    Text(
                      '${r.matricule ?? r.candidateId}'
                      '${r.dispatched ? ' · relevé envoyé${r.dispatchedAt != null ? ' le ${_fmtDateFr(r.dispatchedAt)}' : ''}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate400),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    r.average > 0 ? _fmtNote(r.average) : '—',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: r.average >= 10
                            ? const Color(0xFF047857)
                            : const Color(0xFFDC2626)),
                  ),
                  Text(
                    admis ? 'Admis' : 'Ajourné',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: admis
                            ? const Color(0xFF15803D)
                            : const Color(0xFFDC2626)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          _FedOutlineButton(
            label: 'Télécharger le relevé PDF',
            icon: Icons.picture_as_pdf_outlined,
            busy: _downloadingId == r.candidateId,
            onPressed: (_downloadingAll ||
                    _downloadingId != null ||
                    _dispatching)
                ? null
                : () => _downloadOne(r),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-onglet « Suivi temps réel » — FederisGradeLiveTab.tsx
// (polling 10 s — pattern web, gestion des comptes provisoires non exposée
// par le repository mobile : affichage seul)
// ─────────────────────────────────────────────────────────────────────────────

class _GradesLiveTab extends StatefulWidget {
  const _GradesLiveTab({
    super.key,
    required this.repo,
    required this.examId,
  });

  final PatronatRepository repo;
  final String examId;

  @override
  State<_GradesLiveTab> createState() => _GradesLiveTabState();
}

class _GradesLiveTabState extends State<_GradesLiveTab>
    with WidgetsBindingObserver {
  static const Duration _pollInterval = Duration(seconds: 10);

  _LiveData? _data;
  bool _loading = true;
  bool _live = true;
  Timer? _timer;
  AppLifecycleState? _lifecycle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(false);
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(_pollInterval, (Timer _) {
      if (!_live) return;
      if (_lifecycle != null &&
          _lifecycle != AppLifecycleState.resumed) {
        return;
      }
      _load(true);
    });
  }

  Future<void> _load(bool silent) async {
    if (!silent) setState(() => _loading = true);
    final Map<String, dynamic>? raw = await widget.repo.gradeLive(widget.examId);
    final _LiveData? data = _parseLive(raw);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _data == null) {
      return _FedLoading('Chargement du suivi temps réel…');
    }
    final _LiveData? data = _data;
    if (data == null) {
      return _FedBanner('Suivi indisponible.', tone: _BannerTone.error);
    }
    final List<_LiveSubject> unprepared = data.subjects
        .where((_LiveSubject s) => !s.epreuvePrepared)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Bandeau global + bascule live ───────────────────────────────
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _FedSectionTitle(
                      'Suivi temps réel — saisie des secrétaires',
                      subtitle:
                          '${data.examCode} · ${data.global.secretaries} secrétaire(s)',
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      setState(() => _live = !_live);
                      _startTimer();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: _live
                            ? const Color(0xFFECFDF5)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: _live
                                ? const Color(0xFFA7F3D0)
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _live
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFFCBD5E1),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _live ? 'DIRECT · 10 S' : 'EN PAUSE',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: _live
                                  ? const Color(0xFF047857)
                                  : _kSlate500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                "Les enseignants affectés au poste de secrétariat saisissent les notes depuis leur interface dédiée (compte provisoire). Les soumissions sont mises au propre en temps réel.",
                style: TextStyle(
                    fontSize: 11, color: _kSlate500, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Rappel : matières verrouillées (règle épreuve préparée) ─────
        if (unprepared.isNotEmpty)
          _FedBanner(
            '${unprepared.length} matière(s) encore verrouillée(s) (épreuve non préparée) : '
            '${unprepared.map((_LiveSubject s) => s.name).join(', ')} — la saisie de ces matières est bloquée pour tout le monde, y compris les secrétaires.',
            tone: _BannerTone.warn,
          ),
        const SizedBox(height: 12),
        // ── Compteurs globaux ───────────────────────────────────────────
        SizedBox(
          height: 84,
          child: Row(
            children: <Widget>[
              _FedStatBox(
                  label: 'Candidats', value: '${data.global.candidates}'),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Matières ouvertes',
                  value:
                      '${data.global.subjectsPrepared}/${data.subjects.length}'),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Notes saisies',
                  value:
                      '${data.global.cellsEntered}/${data.global.cellsTotal}'),
              const SizedBox(width: 8),
              _FedStatBox(
                  label: 'Notes soumises',
                  value: '${data.global.cellsSubmitted}',
                  color: const Color(0xFF16A34A)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Aucun secrétaire affecté ────────────────────────────────────
        if (data.assignments.isEmpty)
          _FedEmpty(
            message: 'Aucun secrétaire de saisie affecté',
            sub:
                "Affectez des enseignants au poste de SECRÉTARIAT (avec leur centre et salle de saisie) dans le module « Centres, salles & Surveillants » — leur compte provisoire sera créé automatiquement et cette interface affichera leur progression en direct.",
            icon: Icons.edit_note,
          )
        else
          _FedCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final _LiveAssignment a in data.assignments)
                  _assignmentTile(a),
              ],
            ),
          ),
        const SizedBox(height: 12),
        // ── Activité récente ────────────────────────────────────────────
        if (data.recentActivity.isNotEmpty)
          _FedCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text('ACTIVITÉ RÉCENTE',
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: _kNavy)),
                      ),
                      const Text(
                        '20 dernières notes saisies ou soumises',
                        style: TextStyle(
                            fontSize: 9.5, color: _kSlate400),
                      ),
                    ],
                  ),
                ),
                for (final _LiveActivity r in data.recentActivity)
                  _activityTile(r),
              ],
            ),
          ),
      ],
    );
  }

  Widget _assignmentTile(_LiveAssignment a) {
    final int pct =
        a.cellsTotal > 0 ? ((a.cellsEntered / a.cellsTotal) * 100).round() : 0;
    final (String, Color, Color) st = _kLiveStatusLabels[a.status] ??
        _kLiveStatusLabels['NOT_STARTED']!;
    final bool submitted = a.status == 'SUBMITTED';
    final String accountStatus = (a.accountStatus ?? '').toLowerCase();
    final (String, Color, Color) acc = accountStatus == 'active'
        ? ('Actif', const Color(0xFFF0FDF4), const Color(0xFF15803D))
        : accountStatus == 'suspended'
            ? ('Gelé', const Color(0xFFFFFBEB), const Color(0xFFB45309))
            : (a.accountLogin == null
                ? 'Aucun'
                : (a.accountStatus ?? '—').toString(),
                const Color(0xFFF1F5F9),
                _kSlate500);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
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
                    Text(a.teacherName,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: _kNavy)),
                    Text(a.phone ?? '—',
                        style: const TextStyle(
                            fontSize: 10, color: _kSlate400)),
                  ],
                ),
              ),
              _FedChip(st.$1, bg: st.$2, fg: st.$3),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${a.centerCode != null || a.centerName != null ? '${a.centerCode ?? ''}${a.centerCode != null && a.centerName != null ? ' — ' : ''}${a.centerName ?? ''}' : 'Centre non défini'}'
            '${a.roomCode != null ? ' · Salle ${a.roomCode}' : ' · Toutes salles'}'
            ' · ${a.scopeCandidates} candidat(s)',
            style: const TextStyle(
                fontSize: 10.5, fontWeight: FontWeight.w700, color: _kSlate600),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: a.cellsTotal > 0 ? pct / 100 : 0,
                    minHeight: 6,
                    backgroundColor: const Color(0xFFF1F5F9),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      submitted
                          ? const Color(0xFF10B981)
                          : _kNavy,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text('${a.cellsEntered}/${a.cellsTotal}',
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: _kSlate600)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              if (a.cellsSubmitted > 0) ...<Widget>[
                Text(
                  '${a.cellsSubmitted} soumise(s)',
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF16A34A)),
                ),
                const SizedBox(width: 10),
              ],
              Text('Dernière activité : ${_timeAgo(a.lastActivityAt)}',
                  style: const TextStyle(
                      fontSize: 9.5, color: _kSlate500)),
              const Spacer(),
              _FedChip(acc.$1, bg: acc.$2, fg: acc.$3),
            ],
          ),
          if (a.accountLogin != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(a.accountLogin!,
                  style: TextStyle(
                      fontSize: 9,
                      fontFamily: 'monospace',
                      color: _kSlate400.withValues(alpha: 0.9))),
            ),
        ],
      ),
    );
  }

  Widget _activityTile(_LiveActivity r) {
    final bool submitted = r.status == 'SUBMITTED';
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${r.candidateName}'
                  '${r.tableNumber != null ? ' · Table ${r.tableNumber}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy),
                ),
                Text('${r.subjectName} · ${r.by}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: _kSlate400)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            r.isAbsent ? 'ABS' : _fmtNumPlain(r.score),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: r.isAbsent
                  ? const Color(0xFFEF4444)
                  : r.score >= 10
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFDC2626),
            ),
          ),
          const SizedBox(width: 8),
          _FedChip(
            submitted ? 'Soumis' : 'Brouillon',
            bg: submitted
                ? const Color(0xFFF0FDF4)
                : const Color(0xFFEFF6FF),
            fg: submitted
                ? const Color(0xFF15803D)
                : const Color(0xFF1E40AF),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 72,
            child: Text(
              _timeAgo(r.at),
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 9.5, color: _kSlate400),
            ),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 2. SECTION SAISIE DES NOTES (SECRÉTARIAT) — réplique de FederisSaisiePage.tsx
//    (UI dédiée SAISIE_NOTES : mes affectations saisieMe() → saisie des notes
//    pour l'affectation sélectionnée avec gradeSheet + bulkGrades +
//    submitGrades)
// ═════════════════════════════════════════════════════════════════════════════

class PatronatSaisieSection extends ConsumerStatefulWidget {
  const PatronatSaisieSection({super.key});

  @override
  ConsumerState<PatronatSaisieSection> createState() =>
      _PatronatSaisieSectionState();
}

class _PatronatSaisieSectionState extends ConsumerState<PatronatSaisieSection> {
  PatronatRepository? _repo;
  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  List<SaisieAssignment> _assignments = <SaisieAssignment>[];
  bool _loading = true;
  String? _error;
  String? _activeId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final List<SaisieAssignment> list = await repo.saisieMe();
    if (!mounted) return;
    setState(() {
      _assignments = list;
      _activeId ??= list.isNotEmpty ? list.first.examId : null;
      _loading = false;
    });
  }

  SaisieAssignment? get _selected => _assignments
      .where((SaisieAssignment a) => a.examId == _activeId)
      .firstOrNull;

  @override
  Widget build(BuildContext context) {
    if (_loading) return _FedLoading('Chargement de votre espace de saisie…');
    if (_error != null) return _FedBanner(_error!, tone: _BannerTone.error);
    final SaisieAssignment? assignment = _selected;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const PatronatSectionHeader(
          title: 'Saisie des notes — Secrétariat',
          subtitle: 'Compte provisoire — Secrétaire de saisie',
        ),
        if (assignment == null)
          _FedEmpty(
            message: 'Aucune affectation de saisie pour le moment',
            sub:
                "Votre patronat vous affectera à un centre (et éventuellement une salle) pour la saisie des notes d'un examen — votre interface se remplira automatiquement.",
            icon: Icons.edit_note,
          )
        else ...<Widget>[
          // ── Sélecteur d'affectation (plusieurs examens/centres) ────────
          if (_assignments.length > 1) ...<Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final SaisieAssignment a in _assignments)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _activeId = a.examId),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: a.examId == assignment.examId
                            ? _kNavy
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: a.examId == assignment.examId
                                ? _kNavy
                                : const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        '${a.examLabel} · ${a.centerName ?? '—'}'
                        '${a.roomName != null ? ' · ${a.roomName}' : ''}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: a.examId == assignment.examId
                              ? Colors.white
                              : _kSlate600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          _SaisieGradeGrid(
            key: ValueKey<String>('saisie-grid-${assignment.examId}'),
            repo: repo,
            examId: assignment.examId,
            examLabel: assignment.examLabel,
            centerName: assignment.centerName,
            roomName: assignment.roomName,
            subjectName: assignment.subjectName,
            onReloadAssignments: _load,
          ),
        ],
      ],
    );
  }
}

/// Grille de saisie du secrétaire — miroir de la grille FederisSaisiePage
/// (gradeSheet + bulkGrades + submitGrades, mêmes états et boutons).
class _SaisieGradeGrid extends StatefulWidget {
  const _SaisieGradeGrid({
    super.key,
    required this.repo,
    required this.examId,
    required this.examLabel,
    required this.centerName,
    required this.roomName,
    required this.subjectName,
    required this.onReloadAssignments,
  });

  final PatronatRepository repo;
  final String examId;
  final String examLabel;
  final String? centerName;
  final String? roomName;
  final String? subjectName;
  final VoidCallback onReloadAssignments;

  @override
  State<_SaisieGradeGrid> createState() => _SaisieGradeGridState();
}

class _SaisieGradeGridState extends State<_SaisieGradeGrid> {
  static const int _pageSize = 25;
  static const double _wName = 200;
  static const double _wCm = 52;
  static const double _wCp = 48;
  static const double _wNote = 92;
  static const double _wScore = 128;

  _SheetData? _data;
  final Map<String, Map<String, _GCell>> _cells =
      <String, Map<String, _GCell>>{};
  final Set<String> _dirty = <String>{};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _notice;
  String _search = '';
  int _page = 0;
  final Map<String, TextEditingController> _ctrls =
      <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _rebuildControllers() {
    final List<TextEditingController> old = _ctrls.values.toList();
    _ctrls.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final TextEditingController c in old) {
        c.dispose();
      }
    });
  }

  TextEditingController _ctrl(String key, String initial) =>
      _ctrls.putIfAbsent(key, () => TextEditingController(text: initial));

  bool get _isCepExam => _data?.exam.isPrimary ?? false;
  bool get _submitted => _data?.session.allSubmitted ?? false;
  bool get _examLocked => _data?.session.locked ?? false;
  bool get _editable => !_submitted && !_examLocked;

  Map<String, _GCell> _rowOf(String candidateId) =>
      _cells[candidateId] ?? <String, _GCell>{};

  _GCell _cellOf(String candidateId, String subjectId) =>
      _rowOf(candidateId)[subjectId] ?? _GCell();

  void _setCell(String candidateId, String subjectId, _GCell cell) {
    final Map<String, _GCell> row =
        Map<String, _GCell>.from(_rowOf(candidateId));
    row[subjectId] = cell;
    setState(() {
      _cells[candidateId] = row;
      _dirty.add('$candidateId|$subjectId');
    });
  }

  void _handleScore(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    if (raw.isEmpty) {
      final _GCell current = _cellOf(c.id, s.id);
      _setCell(c.id, s.id, _GCell(score: null, isAbsent: false,
          cm: current.cm, cp: current.cp));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double clamped = value.clamp(0.0, s.maxScore);
    _setCell(c.id, s.id, _GCell(score: clamped, isAbsent: false));
    if (clamped != value) ctrl.text = _fmtNumPlain(clamped);
  }

  void _handleCm(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    if (raw.isEmpty) {
      _setCell(c.id, s.id,
          _GCell(score: null, isAbsent: false, cm: null, cp: null));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double cm = value.clamp(0.0, _kCepCmMax);
    final double minRequise = s.passingScore;
    final double existingCp = _cellOf(c.id, s.id).cp ?? 0;
    final double cp = cm >= minRequise
        ? existingCp.clamp(0.0, _kCepCpMax)
        : 0;
    _setCell(
      c.id,
      s.id,
      _GCell(score: _round2(cm + cp), isAbsent: false, cm: cm, cp: cp),
    );
    if (cm != value) ctrl.text = _fmtNumPlain(cm);
  }

  void _handleCp(_GCandidate c, _GSubject s, String raw,
      TextEditingController ctrl) {
    final _GCell cell = _cellOf(c.id, s.id);
    final double? cm = cell.cm;
    final double minRequise = s.passingScore;
    if (cm == null || cm < minRequise) return;
    if (raw.isEmpty) {
      _setCell(c.id, s.id,
          _GCell(score: cm, isAbsent: false, cm: cm, cp: 0));
      return;
    }
    final double? value = double.tryParse(raw.replaceFirst(',', '.'));
    if (value == null) return;
    final double cp = value.clamp(0.0, _kCepCpMax);
    _setCell(
      c.id,
      s.id,
      _GCell(score: _round2(cm + cp), isAbsent: false, cm: cm, cp: cp),
    );
    if (cp != value) ctrl.text = _fmtNumPlain(cp);
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final Map<String, dynamic>? raw = await widget.repo.gradeSheet(widget.examId);
    final _SheetData? sheet = _parseSheet(raw);
    final Map<String, Map<String, _GCell>> next =
        <String, Map<String, _GCell>>{};
    if (sheet != null) {
      final bool isCep = sheet.exam.isPrimary;
      for (final _GCandidate c in sheet.candidates) {
        final Map<String, _GCell> row = <String, _GCell>{};
        c.scores.forEach((String subjectId, _GCell cell) {
          row[subjectId] = isCep ? _withCepDetail(cell) : cell;
        });
        next[c.id] = row;
      }
    }
    if (!mounted) return;
    setState(() {
      _data = sheet;
      _cells
        ..clear()
        ..addAll(next);
      _dirty.clear();
      _error = sheet == null
          ? 'Impossible de charger la grille de saisie.'
          : null;
      _loading = false;
    });
    _rebuildControllers();
  }

  /// Enregistrer (brouillon) — bulkGrades sur l'examen de l'affectation.
  Future<bool> _save() async {
    if (_dirty.isEmpty) return true;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final List<Map<String, dynamic>> grades = <Map<String, dynamic>>[
        for (final String key in _dirty)
          _gradePayload(key),
      ];
      await widget.repo.bulkGrades(widget.examId, <String, dynamic>{
        'grades': grades,
      });
      await _load();
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Enregistrement impossible.');
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, dynamic> _gradePayload(String key) {
    final List<String> parts = key.split('|');
    final String candidateId = parts[0];
    final String subjectId = parts[1];
    final _GCell cell = _cellOf(candidateId, subjectId);
    // CEP : CM + CP transmis au backend (note /20 = somme).
    if (_isCepExam && !cell.isAbsent && cell.cm != null) {
      return <String, dynamic>{
        'candidateId': candidateId,
        'subjectId': subjectId,
        'cm': cell.cm,
        'cp': cell.cp ?? 0,
        'score': _round2(cell.cm! + (cell.cp ?? 0)),
        'isAbsent': false,
      };
    }
    return <String, dynamic>{
      'candidateId': candidateId,
      'subjectId': subjectId,
      'score': cell.isAbsent ? 0 : cell.score,
      'isAbsent': cell.isAbsent,
    };
  }

  /// Soumettre (verrou) — le patronat suit la progression en temps réel.
  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_dirty.isNotEmpty) {
        final bool saved = await _save();
        if (!saved) return;
      }
      await widget.repo.submitGrades(widget.examId, <String, dynamic>{});
      if (!mounted) return;
      setState(() {
        _notice =
            'Saisie soumise — le patronat a été notifié et met au propre vos saisies.';
      });
      await _load();
      widget.onReloadAssignments();
    } catch (_) {
      if (mounted) setState(() => _error = 'Soumission impossible.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<_GCandidate> get _filtered {
    final List<_GCandidate> candidates =
        _data?.candidates ?? const <_GCandidate>[];
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return candidates;
    return candidates.where((_GCandidate c) {
      final bool cellHit = (_data?.subjects ?? const <_GSubject>[]).any(
          (_GSubject s) {
        final _GCell cell = _cellOf(c.id, s.id);
        return cell.isAbsent || (cell.score?.toString() ?? '').contains(q);
      });
      return c.fullName.toLowerCase().contains(q) ||
          c.matricule.toLowerCase().contains(q) ||
          (c.anonymatCode ?? '').toLowerCase().contains(q) ||
          (c.tableNumber ?? '').contains(q) ||
          cellHit;
    }).toList();
  }

  Future<void> _openSubmitDialog() async {
    final _SheetData? data = _data;
    if (data == null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Soumettre la saisie ?',
      message:
          'Vous allez soumettre les notes saisies pour les ${data.candidates.length} candidats de votre périmètre (${widget.centerName ?? 'périmètre non défini'}${widget.roomName != null ? ' · Salle ${widget.roomName}' : ''}). Après soumission, vos saisies sont verrouillées et mises au propre par le patronat — toute correction exigera une réouverture par le patronat.',
      confirmLabel: 'Confirmer la soumission',
      gold: true,
    );
    if (ok) await _submit();
  }

  @override
  Widget build(BuildContext context) {
    final _SheetData? data = _data;
    if (_loading && data == null) {
      return _FedLoading('Chargement de votre espace de saisie…');
    }
    if (_error != null && data == null) {
      return _FedBanner(_error!, tone: _BannerTone.error);
    }
    if (data == null) return const SizedBox.shrink();

    final bool isCep = _isCepExam;
    final List<_GSubject> subjects = data.subjects;
    final List<_GSubject> unprepared =
        subjects.where((_GSubject s) => !s.epreuvePrepared).toList();
    final int subjectsPrepared =
        subjects.where((_GSubject s) => s.epreuvePrepared).length;
    final List<_GCandidate> filtered = _filtered;
    final int totalPages = (filtered.length / _pageSize).ceil().clamp(1, 1 << 30);
    final int safePage = _page.clamp(0, totalPages - 1);
    final List<_GCandidate> pageRows =
        filtered.skip(safePage * _pageSize).take(_pageSize).toList();
    final int fillPct = data.filling.totalCells > 0
        ? (((data.filling.gradedCells / data.filling.totalCells) * 100)
                .round())
            .clamp(0, 100)
        : 0;
    final double groupW = _wCm + _wCp + _wNote;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Carte examen / périmètre ────────────────────────────────────
        _FedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _FedChip(widget.examLabel.toUpperCase(),
                      bg: _kNavy, fg: Colors.white),
                  Text(widget.examLabel,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kNavy)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${widget.centerName ?? 'Centre non défini'}'
                '${widget.roomName != null ? ' · Salle ${widget.roomName}' : ' · Toutes salles'}'
                '${widget.subjectName != null ? ' · Matière : ${widget.subjectName}' : ''}',
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _kSlate600),
              ),
              Text(
                '${data.candidates.length} candidat(s) à saisir',
                style: const TextStyle(fontSize: 11, color: _kSlate500),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Text('PROGRESSION',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: _kSlate500)),
                  const Spacer(),
                  Text(
                    '${data.filling.gradedCells}/${data.filling.totalCells} notes',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _kNavy),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value:
                      data.filling.totalCells > 0 ? fillPct / 100 : 0,
                  minHeight: 8,
                  backgroundColor: const Color(0xFFF1F5F9),
                  valueColor: AlwaysStoppedAnimation<Color>(_submitted
                      ? const Color(0xFF10B981)
                      : _kNavy),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _submitted
                    ? 'Saisie soumise — verrouillée (réouverture par le patronat)'
                    : _examLocked
                        ? 'Résultats publiés — saisie verrouillée'
                        : '$subjectsPrepared matière(s) ouverte(s) à la saisie',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _kSlate400),
              ),
              if (unprepared.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${unprepared.length} matière(s) verrouillée(s) — épreuve non préparée',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF92400E)),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${unprepared.map((_GSubject s) => s.name).join(', ')} — le patronat doit préparer l\'épreuve (ou la marquer « déjà préparée ») pour ouvrir la saisie de ces matières.',
                        style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFFB45309),
                            height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Barre d'actions ─────────────────────────────────────────────
        _FedCard(
          padding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            children: <Widget>[
              _FedSearchField(
                hint:
                    'Rechercher un candidat (nom, matricule, n° de table, anonymat)…',
                onChanged: (String v) => setState(() {
                  _search = v;
                  _page = 0;
                }),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  _FedOutlineButton(
                    label: _dirty.isEmpty
                        ? 'Enregistrer'
                        : 'Enregistrer (${_dirty.length})',
                    busy: _saving,
                    onPressed:
                        !_editable || _dirty.isEmpty ? null : _save,
                  ),
                  const SizedBox(width: 8),
                  if (_submitted)
                    _FedChip('Soumis',
                        bg: const Color(0xFFECFDF5),
                        fg: const Color(0xFF047857))
                  else
                    _FedButton(
                      label: 'Soumettre la saisie',
                      gold: true,
                      busy: _saving,
                      onPressed: !_editable ||
                              data.filling.gradedCells == 0
                          ? null
                          : _openSubmitDialog,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(_notice!),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: 12),
          _FedBanner(_error!, tone: _BannerTone.error),
        ],
        const SizedBox(height: 12),
        // ── Grille candidats × matières ─────────────────────────────────
        _FedCard(
          padding: EdgeInsets.zero,
          child: subjects.isEmpty || data.candidates.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: <Widget>[
                      Text(
                        data.candidates.isEmpty
                            ? 'Aucun candidat dans votre périmètre'
                            : 'Aucune matière pour cet examen',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF334155)),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        data.candidates.isEmpty
                            ? "Aucun candidat n'est rattaché au centre / à la salle qui vous a été attribué(e)."
                            : "Le patronat n'a pas encore défini les matières de cet examen.",
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 11, color: _kSlate500, height: 1.4),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: <Widget>[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Container(
                            color: const Color(0xFFF7F9FC),
                            child: Row(<Widget>[
                              _saiHead(_wName, 'Candidat'),
                              for (final _GSubject s in subjects)
                                Container(
                                  width: isCep ? groupW : _wScore,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: !s.epreuvePrepared
                                        ? const Color(0xFFFFFBEB)
                                            .withValues(alpha: 0.7)
                                        : null,
                                  ),
                                  alignment: Alignment.center,
                                  child: Column(
                                    children: <Widget>[
                                      Text(
                                        '${s.name}${s.perfectionnement && isCep ? ' *' : ''}'
                                        '${!s.epreuvePrepared ? ' · verrouillée' : ''}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w800,
                                            color: s.epreuvePrepared
                                                ? _kSlate600
                                                : const Color(0xFFB45309)),
                                      ),
                                      Text(
                                        isCep
                                            ? 'min. ${_fmtNumPlain(s.passingScore)}'
                                            : '/${_fmtNumPlain(s.maxScore)}'
                                            '${s.coefficient != 1 ? ' · coef ${_fmtNumPlain(s.coefficient)}' : ''}',
                                        style: const TextStyle(
                                            fontSize: 7.5,
                                            fontWeight: FontWeight.w700,
                                            color: _kSlate400),
                                      ),
                                    ],
                                  ),
                                ),
                            ]),
                          ),
                          if (isCep)
                            Container(
                              color: const Color(0xFFF0F4FA),
                              child: Row(<Widget>[
                                _saiHead(_wName, ''),
                                for (final _GSubject s in subjects) ...<Widget>[
                                  _saiHead(_wCm, 'CM /18',
                                      color: _kNavy),
                                  _saiHead(_wCp, 'CP /2',
                                      color: const Color(0xFFB45309)),
                                  _saiHead(_wNote, 'Note /20 · ABS',
                                      color: const Color(0xFF047857)),
                                ],
                              ]),
                            ),
                          for (int i = 0; i < pageRows.length; i++)
                            _saiDataRow(pageRows[i], i, isCep, subjects),
                        ],
                      ),
                    ),
                    if (filtered.length > _pageSize)
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: <Widget>[
                            Text(
                              '${filtered.length} candidat(s) · page ${safePage + 1}/$totalPages',
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: _kSlate400),
                            ),
                            const Spacer(),
                            _FedOutlineButton(
                              label: 'Précédent',
                              onPressed: safePage == 0
                                  ? null
                                  : () =>
                                      setState(() => _page = safePage - 1),
                            ),
                            const SizedBox(width: 8),
                            _FedOutlineButton(
                              label: 'Suivant',
                              onPressed: safePage >= totalPages - 1
                                  ? null
                                  : () =>
                                      setState(() => _page = safePage + 1),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _saiHead(double w, String label, {Color color = _kSlate400}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      alignment: Alignment.center,
      child: Text(label.toUpperCase(),
          style: TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
              color: color)),
    );
  }

  Widget _saiDataRow(
      _GCandidate c, int idx, bool isCep, List<_GSubject> subjects) {
    final Color zebra = idx % 2 == 1 ? const Color(0xFFF8FAFC) : Colors.white;
    final List<Widget> cells = <Widget>[
      Container(
        width: _wName,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(color: zebra),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(c.fullName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: _kNavy)),
            Text(
              <String>[
                if (c.tableNumber != null) 'Table ${c.tableNumber}',
                if (c.anonymatCode != null) c.anonymatCode!,
                if (c.matricule.isNotEmpty) c.matricule,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9, color: _kSlate400),
            ),
          ],
        ),
      ),
    ];
    for (final _GSubject s in subjects) {
      final _GCell cell = _cellOf(c.id, s.id);
      final bool absent = cell.isAbsent;
      final bool locked = !s.epreuvePrepared || !_editable;
      final Color cellBg = absent
          ? const Color(0xFFFEF2F2).withValues(alpha: 0.6)
          : (!s.epreuvePrepared
              ? const Color(0xFFFFFBEB).withValues(alpha: 0.4)
              : zebra);
      if (isCep) {
        final double? cm = absent ? null : cell.cm;
        final double? cp = absent ? null : cell.cp;
        final double? note = _cepNote(cell);
        final double minRequise = s.passingScore;
        final bool cpEnabled =
            !absent && !locked && cm != null && cm >= minRequise;
        cells.addAll(<Widget>[
          _saiCell(_wCm, cellBg, _numInput(
            key: '${c.id}|${s.id}-cm',
            initial: cm == null ? '' : _fmtNumPlain(cm),
            enabled: _editable && !absent && !locked,
            maxScore: _kCepCmMax,
            errorBg: absent,
            locked: locked && !absent,
            onChanged: (String raw) => _handleCm(c, s, raw,
                _ctrl('${c.id}|${s.id}-cm', '')),
          )),
          _saiCell(_wCp, cellBg, _numInput(
            key: '${c.id}|${s.id}-cp',
            initial: cp == null ? '' : _fmtNumPlain(cp),
            enabled: _editable && cpEnabled,
            maxScore: _kCepCpMax,
            errorBg: absent,
            locked: !cpEnabled,
            ok: cpEnabled,
            gold: true,
            onChanged: (String raw) => _handleCp(c, s, raw,
                _ctrl('${c.id}|${s.id}-cp', '')),
          )),
          _saiCell(
            _wNote,
            cellBg,
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  decoration: BoxDecoration(
                    color: absent
                        ? const Color(0xFFFEF2F2)
                        : note != null
                            ? (note >= 10
                                ? const Color(0xFFD1FAE5)
                                : const Color(0xFFFEE2E2))
                            : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    absent ? 'ABS' : (note != null ? _fmtNumPlain(note) : '—'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      color: absent
                          ? const Color(0xFFF87171)
                          : note != null
                              ? (note >= 10
                                  ? const Color(0xFF166534)
                                  : const Color(0xFFB91C1C))
                              : _kSlate400,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _absChip(c, s, locked: locked),
              ],
            ),
          ),
        ]);
      } else {
        final double? score = absent ? null : cell.score;
        cells.add(_saiCell(
          _wScore,
          cellBg,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 72,
                child: _numInput(
                  key: '${c.id}|${s.id}',
                  initial: score == null ? '' : _fmtNumPlain(score),
                  enabled: _editable && !absent && !locked,
                  maxScore: s.maxScore,
                  errorBg: absent,
                  locked: locked && !absent,
                  ok: score != null && score >= 10,
                  green: true,
                  onChanged: (String raw) =>
                      _handleScore(c, s, raw, _ctrl('${c.id}|${s.id}', '')),
                ),
              ),
              const SizedBox(width: 6),
              _absChip(c, s, locked: locked),
            ],
          ),
        ));
      }
    }
    return Row(cells);
  }

  Widget _saiCell(double w, Color bg, Widget child) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg),
      child: child,
    );
  }

  /// Bouton « ABS » du secrétaire (marquer absent — exclu des calculs).
  Widget _absChip(_GCandidate c, _GSubject s, {required bool locked}) {
    final _GCell cell = _cellOf(c.id, s.id);
    final bool absent = cell.isAbsent;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: locked
          ? null
          : () {
              final bool next = !absent;
              _setCell(
                c.id,
                s.id,
                _GCell(
                  score: next ? 0 : null,
                  isAbsent: next,
                  cm: next ? 0 : null,
                  cp: next ? 0 : null,
                ),
              );
            },
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: absent ? const Color(0xFFFEF2F2) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
              color: absent
                  ? const Color(0xFFFECACA)
                  : const Color(0xFFE2E8F0)),
        ),
        child: Text(
          'ABS',
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w900,
            color: absent
                ? const Color(0xFFDC2626)
                : _kSlate400,
          ),
        ),
      ),
    );
  }

  Widget _numInput({
    required String key,
    required String initial,
    required bool enabled,
    required double maxScore,
    required ValueChanged<String> onChanged,
    bool errorBg = false,
    bool locked = false,
    bool ok = false,
    bool gold = false,
    bool green = false,
  }) {
    final TextEditingController ctrl = _ctrl(key, initial);
    Color border = const Color(0xFFE2E8F0);
    Color fill = Colors.white;
    Color fg = const Color(0xFF1E293B);
    if (errorBg) {
      border = const Color(0xFFFECACA);
      fill = const Color(0xFFFEF2F2);
      fg = const Color(0xFFF87171);
    } else if (locked) {
      border = const Color(0xFFFDE68A);
      fill = const Color(0xFFFFFBEB).withValues(alpha: 0.6);
      fg = _kSlate400;
    } else if (ok) {
      border = const Color(0xFFA7F3D0);
      fill = gold
          ? const Color(0xFFFFFBEB).withValues(alpha: 0.7)
          : const Color(0xFFECFDF5);
      fg = green
          ? const Color(0xFF047857)
          : gold
              ? const Color(0xFF92400E)
              : const Color(0xFF166534);
    }
    return TextField(
      controller: ctrl,
      enabled: enabled,
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true, signed: false),
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg),
      onChanged: (String raw) {
        if (!enabled) return;
        onChanged(raw);
      },
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: fill,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: border),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 3. SECTION DÉLIBÉRATION & RELEVÉS — réplique de FederisDeliberationsPage.tsx
//    (sélecteur d'examen, tableau du jury, lancement, cas limites, clôture,
//    publication, lien public de consultation, relevés PDF)
// ═════════════════════════════════════════════════════════════════════════════

class PatronatDeliberationsSection extends ConsumerStatefulWidget {
  const PatronatDeliberationsSection({super.key});

  @override
  ConsumerState<PatronatDeliberationsSection> createState() =>
      _PatronatDeliberationsSectionState();
}

class _PatronatDeliberationsSectionState
    extends ConsumerState<PatronatDeliberationsSection> {
  PatronatRepository? _repo;
  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  List<FederisExam> _exams = <FederisExam>[];
  bool _examsLoading = true;
  String? _examId;
  _BoardData? _board;
  bool _loading = true;
  String? _error;
  String? _notice;
  String? _working; // run | close | publish | link-create | link-extend | link-revoke | dispatch
  String _moduleTab = 'deliberation'; // deliberation | releves
  String _searchAdm = '';
  String _searchAjo = '';
  bool _casesOpen = false;
  final Map<String, String> _caseComments = <String, String>{};
  final Map<String, TextEditingController> _caseCtrl =
      <String, TextEditingController>{};
  final TextEditingController _juryCtrl = TextEditingController();
  int _linkHours = _kDefaultLinkHours;
  bool _copiedLink = false;
  Timer? _copiedTimer;
  String _role = '';

  @override
  void initState() {
    super.initState();
    _role = ref.read(authControllerProvider).user?.role ?? '';
    _loadExams();
  }

  @override
  void dispose() {
    _juryCtrl.dispose();
    for (final TextEditingController c in _caseCtrl.values) {
      c.dispose();
    }
    _copiedTimer?.cancel();
    super.dispose();
  }

  bool get _canDeliberate => canWritePatronat(_role, 'candidates');
  bool get _canPublish =>
      normalizePatronatRole(_role) == PatronatFunction.coordonnateur;

  Future<void> _loadExams() async {
    setState(() => _examsLoading = true);
    final List<FederisExam> exams = await repo.exams();
    String? firstId;
    if (exams.isNotEmpty) {
      final Map<String, List<FederisExam>> grouped = _grouped(exams);
      for (final (String, String) t in _kExamTypes) {
        final List<FederisExam>? list = grouped[t.$1];
        if (list != null && list.isNotEmpty) {
          firstId = list.first.id;
          break;
        }
      }
      firstId ??= exams.first.id;
    }
    if (!mounted) return;
    setState(() {
      _exams = exams;
      _examId = firstId;
      _examsLoading = false;
    });
    await _load();
  }

  Map<String, List<FederisExam>> _grouped(List<FederisExam> exams) {
    final Map<String, List<FederisExam>> map = <String, List<FederisExam>>{};
    for (final FederisExam ex in exams) {
      map.putIfAbsent(ex.examType, () => <FederisExam>[]).add(ex);
    }
    return map;
  }

  FederisExam? get _selectedExam =>
      _exams.where((FederisExam e) => e.id == _examId).firstOrNull;
  String? get _activeType => _selectedExam?.examType;
  List<FederisExam> get _typeExams =>
      _activeType == null
          ? const <FederisExam>[]
          : (_grouped(_exams)[_activeType!] ?? const <FederisExam>[]);
  List<(String, String)> get _visibleTypes => <(String, String)>[
        for (final (String, String) t in _kExamTypes)
          if ((_grouped(_exams)[t.$1] ?? const <FederisExam>[]).isNotEmpty) t,
      ];
  int _typeCount(String type) => (_grouped(_exams)[type] ?? const <FederisExam>[])
      .fold(0, (int sum, FederisExam e) => sum + e.candidatesCount);

  String get _modelLabel {
    final _BoardData? board = _board;
    if (board != null && board.rules.averageModel.isNotEmpty) {
      return board.rules.averageModel == 'simple'
          ? "Moyenne simple — Σ notes / nombre d'épreuves"
          : 'Moyenne pondérée — Σ(note × coef) / Σ coef';
    }
    return _activeType == null ? '' : (_kDelibModelLabels[_activeType] ?? '');
  }

  (String, Color, Color) get _workflow {
    final _BoardData? board = _board;
    final _BoardDeliberation? d = board?.deliberation;
    if (board != null &&
        (board.examStatus == 'RESULTS_PUBLISHED' || d?.status == 'PUBLISHED')) {
      return (
        'Résultats publiés',
        const Color(0xFFDCFCE7),
        const Color(0xFF166534)
      );
    }
    if (d?.status == 'IN_PROGRESS') {
      return (
        'Délibération en cours — cas à trancher',
        const Color(0xFFFEF3C7),
        const Color(0xFF92400E)
      );
    }
    if (d?.status == 'COMPLETED') {
      return (
        'Délibération clôturée — publication possible',
        const Color(0xFFE0E7FF),
        const Color(0xFF3730A3)
      );
    }
    if (board?.hasNotes ?? false) {
      return ('Prêt à délibérer', const Color(0xFFDBEAFE), const Color(0xFF1E40AF));
    }
    return (
      'Notes en cours de saisie',
      const Color(0xFFF1F5F9),
      const Color(0xFF475569)
    );
  }

  Future<void> _load({bool silent = false}) async {
    final String? examId = _examId;
    if (examId == null) return;
    if (!silent) setState(() => _loading = true);
    setState(() => _error = null);
    final Map<String, dynamic>? raw = await repo.deliberationBoard(examId);
    final _BoardData? board = _parseBoard(raw);
    if (!mounted) return;
    setState(() {
      _board = board;
      _error = board == null ? 'Impossible de charger la délibération.' : null;
      _loading = false;
      if (board?.deliberation != null &&
          (board!.deliberation!.pendingCases > 0)) {
        _casesOpen = true;
      }
    });
  }

  void _switchType(String type) {
    final List<FederisExam>? list = _grouped(_exams)[type];
    if (list == null || list.isEmpty) return;
    setState(() {
      _examId = list.first.id;
      _notice = null;
      _casesOpen = false;
      _moduleTab = 'deliberation';
      _board = null;
    });
    _load();
  }

  void _selectExam(String id) {
    setState(() {
      _examId = id;
      _notice = null;
      _casesOpen = false;
      _moduleTab = 'deliberation';
      _board = null;
    });
    _load();
  }

  // ── Workflow du jury ─────────────────────────────────────────────────────

  Future<void> _runDeliberation() async {
    final String? examId = _examId;
    if (examId == null) return;
    if (_juryCtrl.text.trim().isEmpty) {
      if (mounted) setState(() => _error = 'Le nom du jury est obligatoire.');
      return;
    }
    setState(() => _working = 'run');
    try {
      await repo.openDeliberation(examId, <String, dynamic>{
        'juryName': _juryCtrl.text.trim(),
      });
      final String jury = _juryCtrl.text.trim();
      _juryCtrl.clear();
      if (!mounted) return;
      setState(() {
        _notice = 'Délibération lancée par le jury « $jury ».';
        _error = null;
      });
      await _load(silent: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Lancement impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  /// Modale « Lancer la délibération » (nom officiel du jury — champs web).
  Future<void> _openRunDialog() async {
    setState(() => _error = null);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) {
        String? runError;
        bool busy = false;
        return StatefulBuilder(
          builder: (BuildContext ctx, void Function(void Function()) setD) {
            final _BoardData? board = _board;
            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: const Text('Lancer la délibération',
                  style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: _kNavy)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Jury « ${board?.examCode ?? '—'} » · seuils : admission '
                      '${_fmtNote(board?.rules.passMark)}/20, rachat '
                      '${_fmtNote(board?.rules.rescueMark)}/20'
                      '${board?.rules.isCustom == true ? ' (règle personnalisée)' : ' (valeurs par défaut)'}',
                      style: const TextStyle(
                          fontSize: 11, color: _kSlate500, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    _FedField(
                      controller: _juryCtrl,
                      label: 'Nom officiel du jury',
                      hint:
                          'ex : Jury national BEPC 2026 — Session principale',
                      maxLength: 190,
                    ),
                    const SizedBox(height: 10),
                    _FedBanner(
                      'La délibération applique les règles de calcul en vigueur : moyenne ≥ ${_fmtNote(board?.rules.passMark)}/20 → admis ; entre ${_fmtNote(board?.rules.rescueMark)} et ${_fmtNote(board?.rules.passMark)} → cas limite à trancher ; en dessous → ajourné. Les notes sont verrouillées (VALIDATED) et l\'examen passe en « Délibéré ».',
                      tone: _BannerTone.info,
                    ),
                    if (runError != null) ...<Widget>[
                      const SizedBox(height: 10),
                      _FedBanner(runError!, tone: _BannerTone.error),
                    ],
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Annuler'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          if (_juryCtrl.text.trim().isEmpty) {
                            setD(() =>
                                runError = 'Le nom du jury est obligatoire.');
                            return;
                          }
                          setD(() => busy = true);
                          await _runDeliberation();
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                  child: Text('Délibérer',
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: busy ? _kSlate400 : _kNavy)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Mise à jour d'un cas du jury (APPROVED | REJECTED).
  Future<void> _decideCase(_BoardCase kase, String decision) async {
    final _BoardDeliberation? d = _board?.deliberation;
    if (d == null || _working != null) return;
    setState(() => _working = 'case-${kase.id}');
    try {
      await repo.updateDeliberationCase(
        d.id,
        kase.id,
        <String, dynamic>{
          'decision': decision,
          if ((_caseComments[kase.id] ?? '').trim().isNotEmpty)
            'comments': _caseComments[kase.id]!.trim(),
        },
      );
      if (!mounted) return;
      setState(() {
        _notice =
            '${kase.firstName} ${kase.lastName} — ${decision == 'APPROVED' ? 'admis(e) par le jury' : 'ajourné(e) par le jury'}.';
        _error = null;
      });
      await _load(silent: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Décision impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _closeDeliberation() async {
    final _BoardDeliberation? d = _board?.deliberation;
    if (d == null || _working != null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Clôturer la délibération ?',
      message:
          'Les décisions du jury seront figées. La publication des résultats pourra ensuite être effectuée par le coordonnateur.',
      confirmLabel: 'Clôturer',
    );
    if (!ok) return;
    setState(() => _working = 'close');
    try {
      await repo.closeDeliberation(d.id);
      if (!mounted) return;
      setState(() {
        _notice =
            'Délibération clôturée — ${d.passedCount} admis(e)s, ${d.failedCount} ajourné(e)s${d.successRate != null ? ', taux de réussite ${_fmtNote(d.successRate)} %' : ''}.';
        _error = null;
      });
      await _load(silent: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Clôture impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _publishResults() async {
    final _BoardDeliberation? d = _board?.deliberation;
    final String? examId = _examId;
    if (d == null || examId == null || _working != null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Publier officiellement les résultats ?',
      message:
          "La liste de délibération devient officielle pour l'examen ${_board?.examCode ?? ''} : les parents et les écoles sont notifiés et les relevés peuvent être envoyés.",
      details: <(String, String)>[
        ('Admis(e)s', '${_board?.admissibles ?? 0}'),
        ('Ajourné(e)s', '${_board?.ajournes ?? 0}'),
        (
          'Taux de réussite',
          _board?.successRate != null ? '${_fmtNote(_board!.successRate)} %' : '—'
        ),
      ],
      warning:
          "Action officielle et irréversible : les notes sont définitivement verrouillées et l'examen passe en « Résultats publiés ».",
      note:
          "Pensez ensuite à envoyer les relevés de notes aux écoles — admissibles et ajournés (chaque candidat reçoit son relevé dans son école).",
      confirmLabel: 'Publier les résultats',
    );
    if (!ok) return;
    setState(() => _working = 'publish');
    try {
      await repo.publishDeliberation(d.id);
      await _load(silent: true);
      // Comptages publiés via /results (la réponse du POST web est perdue —
      // le repository mobile ne retourne pas le corps de la publication).
      String notice = 'Résultats publiés.';
      final Map<String, dynamic>? res = await repo.results(examId);
      if (res != null) {
        final num? admitted = nOf(res['admitted'] ??
            res['admis'] ??
            res['passedCount'] ??
            res['admissibles']);
        final num? failed = nOf(
            res['failed'] ?? res['ajournes'] ?? res['failedCount']);
        if (admitted != null && failed != null) {
          notice =
              'Résultats publiés — ${admitted.toInt()} admis(e)s, ${failed.toInt()} ajourné(e)s.';
        }
      }
      if (!mounted) return;
      setState(() {
        _notice = notice;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Publication impossible.';
        });
      }
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  // ── Lien public de consultation (parents) ────────────────────────────────

  String _publicResultUrl(String? token) =>
      token == null || token.isEmpty ? '' : '/federis/resultats/$token';

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    setState(() => _copiedLink = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _copiedLink = false);
    });
  }

  Future<void> _doCreateLink() async {
    final String? examId = _examId;
    if (examId == null || _working != null) return;
    setState(() => _working = 'link-create');
    try {
      await repo.createPublicLink(examId, <String, dynamic>{
        'durationHours': _linkHours,
      });
      await _load(silent: true);
      if (!mounted) return;
      setState(() {
        _notice =
            "Lien de consultation généré${_board?.publicLink?.expiresAt != null ? " — valide jusqu'au ${_fmtDateFr(_board!.publicLink!.expiresAt)} : ${_publicResultUrl(_board!.publicLink!.token)}" : ''}.";
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Génération impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _doExtendLink() async {
    final String? examId = _examId;
    if (examId == null || _working != null) return;
    setState(() => _working = 'link-extend');
    try {
      await repo.extendPublicLink(examId, <String, dynamic>{
        'durationHours': _linkHours,
      });
      await _load(silent: true);
      if (!mounted) return;
      setState(() {
        _notice =
            "Lien prolongé${_board?.publicLink?.expiresAt != null ? " — nouvelle expiration le ${_fmtDateFr(_board!.publicLink!.expiresAt)}." : ''}";
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Prolongation impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _doRevokeLink() async {
    final String? examId = _examId;
    if (examId == null || _working != null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Révoquer le lien de consultation ?',
      message:
          'La page de consultation des parents devient immédiatement inaccessible (lien expiré pour tous les visiteurs). Un nouveau lien pourra être généré ensuite, avec un nouveau token.',
      details: <(String, String)>[
        ('Examen',
            '${_board?.examCode ?? ''} — ${_board?.examName ?? ''}'),
        ('Expire sinon le', _fmtDateFr(_board?.publicLink?.expiresAt)),
      ],
      warning:
          'Les parents qui ont encore le lien recevront le message « lien révoqué ».',
      confirmLabel: 'Révoquer maintenant',
      danger: true,
    );
    if (!ok) return;
    setState(() => _working = 'link-revoke');
    try {
      await repo.revokePublicLink(examId);
      if (!mounted) return;
      setState(() {
        _notice =
            'Lien de consultation révoqué — la page des parents est désormais inaccessible.';
        _error = null;
      });
      await _load(silent: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Révocation impossible.');
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  /// Modale durée du lien (générer / prolonger — mêmes champs que le web).
  Future<void> _openLinkModal({required bool create}) async {
    int hours = create ? _kDefaultLinkHours : (_board?.publicLink?.durationHours ?? _kDefaultLinkHours);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setD) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16)),
            title: Text(
              create
                  ? 'Générer un lien de consultation'
                  : 'Prolonger le lien de consultation',
              style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: _kNavy),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    create
                        ? "Un nouveau token est généré — l'ancien lien (le cas échéant) devient invalide."
                        : "Le lien actuel est conservé — seule la date d'expiration change.",
                    style: const TextStyle(
                        fontSize: 11, color: _kSlate500, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  _FedDropdown(
                    label: 'Nouvelle durée de validité',
                    value: '$hours',
                    items: <(String, String)>[
                      for (final (int, String) o in _kLinkDurations)
                        ('${o.$1}', o.$2),
                    ],
                    onChanged: (String? v) =>
                        setD(() => hours = int.tryParse(v ?? '') ?? _kDefaultLinkHours),
                  ),
                  const SizedBox(height: 10),
                  _FedBanner(
                    "Passée cette durée, la page des parents affiche « lien expiré » — vous pourrez alors prolonger ou régénérer le lien à tout moment.",
                    tone: _BannerTone.info,
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Annuler'),
              ),
              TextButton(
                onPressed: _working != null
                    ? null
                    : () async {
                        setD(() => _linkHours = hours);
                        Navigator.of(ctx).pop();
                        if (create) {
                          await _doCreateLink();
                        } else {
                          await _doExtendLink();
                        }
                      },
                child: Text(
                  create ? 'Générer le lien' : 'Prolonger',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _working != null ? _kSlate400 : _kNavy),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Distribution & PDF ───────────────────────────────────────────────────

  Future<void> _dispatchReleves() async {
    final String? examId = _examId;
    if (examId == null || _working != null) return;
    final bool ok = await _fedConfirm(
      context,
      title: 'Envoyer les relevés de notes aux écoles ?',
      message:
          "Chaque école rattachée recevra les relevés de notes des candidats qu'elle a présentés et sera notifiée immédiatement dans son espace Academia Helm.",
      details: <(String, String)>[
        ('Examen',
            '${_board?.examCode ?? ''} — ${_board?.examName ?? ''}'),
        ('Candidats', '${_board?.totalCandidates ?? 0}'),
        ('Admissibles', '${_board?.admissibles ?? 0}'),
        ('Ajourné(e)s', '${_board?.ajournes ?? 0}'),
        ('Écoles destinataires', '${_board?.dispatchSchools ?? 0}'),
      ],
      note:
          "Un nouvel envoi actualise les documents déjà distribués (décisions à jour). Le détail de chaque relevé se trouve dans le sous-onglet « Relevé de notes » de ce module.",
      confirmLabel: 'Envoyer aux écoles',
      gold: true,
    );
    if (!ok) return;
    setState(() => _working = 'dispatch');
    try {
      await repo.dispatchReleves(examId);
      if (!mounted) return;
      setState(() {
        _notice = 'Relevés envoyés aux écoles.';
        _error = null;
      });
      await _load(silent: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Envoi impossible.';
        });
      }
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  /// « Liste PDF » — liste officielle de délibération (backend, même route
  /// que le web) — ExportService.
  Future<void> _downloadDeliberationPdf() async {
    final String? examId = _examId;
    final _BoardData? board = _board;
    if (examId == null || board == null || _working != null) return;
    setState(() => _working = 'pdf');
    await ExportService.runWithLoader(
      context,
      'Génération de la liste de délibération…',
      'Liste de délibération générée.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/federis/exams/$examId/pdf/deliberation',
        fallbackFileName: 'Liste_Deliberation_${board.examCode}.pdf',
        shareText:
            'Liste officielle de délibération — Academia Federis.',
      ),
    );
    if (mounted) setState(() => _working = null);
  }

  // ── Filtrage des tableaux ────────────────────────────────────────────────

  List<_BoardRow> _filterRows(List<_BoardRow> rows, String q) {
    final String needle = q.trim().toLowerCase();
    if (needle.isEmpty) return rows;
    return rows
        .where((_BoardRow r) =>
            r.fullName.toLowerCase().contains(needle) ||
            r.matricule.toLowerCase().contains(needle) ||
            r.school.toLowerCase().contains(needle))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final _BoardData? board = _board;
    final FederisExam? selected = _selectedExam;
    final (String, Color, Color) workflow = _workflow;
    final List<_BoardRow> admissibles =
        _filterRows(board?.admissibleRows ?? const <_BoardRow>[], _searchAdm);
    final List<_BoardRow> ajournes =
        _filterRows(board?.ajourneRows ?? const <_BoardRow>[], _searchAjo);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module délibération'),
        const PatronatSectionHeader(
          title: 'Délibération',
          subtitle:
              'Délibération du jury, publication des résultats et envoi des relevés de notes, examen par examen.',
        ),
        SizedBox(
          height: 96,
          child: Row(
            children: <Widget>[
              Expanded(
                child: PatronatKpiCard(
                  label: 'Candidats',
                  value: '${board?.totalCandidates ?? 0}',
                  icon: Icons.groups,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PatronatKpiCard(
                  label: 'Admissibles',
                  value: '${board?.admissibles ?? 0}',
                  icon: Icons.emoji_events_outlined,
                  color: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PatronatKpiCard(
                  label: 'Ajournés',
                  value: '${board?.ajournes ?? 0}',
                  icon: Icons.highlight_off,
                  color: const Color(0xFFDC2626),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PatronatKpiCard(
                  label: 'Taux de réussite',
                  value: board?.successRate != null
                      ? '${_fmtNote(board!.successRate)} %'
                      : '—',
                  icon: Icons.percent,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _NotesExamSelector(
          loading: _examsLoading,
          visibleTypes: _visibleTypes,
          activeType: _activeType,
          typeCounts: <String, int>{
            for (final (String, String) t in _kExamTypes) t.$1: _typeCount(t.$1),
          },
          onSwitchType: _switchType,
          typeExams: _typeExams,
          examId: _examId,
          onExamChanged: _selectExam,
          modelLabel: _modelLabel.isEmpty ? null : _modelLabel,
          workflow: workflow,
        ),
        if (_examId != null) ...<Widget>[
          const SizedBox(height: 14),
          _FedSubTabs(
            active: _moduleTab,
            onSelect: (String k) => setState(() => _moduleTab = k),
            items: const <(String, String)>[
              ('deliberation', 'Délibération'),
              ('releves', 'Relevé de notes'),
            ],
          ),
          const SizedBox(height: 14),
          if (_moduleTab == 'deliberation') ...<Widget>[
            if (_loading && board == null)
              _FedLoading('Chargement de la délibération…')
            else if (_error != null && board == null)
              _FedBanner(_error!, tone: _BannerTone.error)
            else if (board != null) ...<Widget>[
              // ── Bandeau règles + actions ──────────────────────────────
              _FedCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(
                            fontSize: 11.5,
                            color: _kSlate600,
                            height: 1.5),
                        children: <InlineSpan>[
                          const TextSpan(text: 'Seuils appliqués : admission ≥ '),
                          TextSpan(
                              text: '${_fmtNote(board.rules.passMark)}/20',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF111827))),
                          const TextSpan(text: ' · rachat ≥ '),
                          TextSpan(
                              text: '${_fmtNote(board.rules.rescueMark)}/20',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF111827))),
                          const TextSpan(text: ' — '),
                          TextSpan(
                              text: board.rules.isCustom
                                  ? 'règle personnalisée (Paramètres → Règles de calcul)'
                                  : 'valeurs par défaut (personnalisables dans Paramètres → Règles de calcul)'),
                          const TextSpan(text: ' · '),
                          TextSpan(
                              text: board.rules.averageModel == 'simple'
                                  ? 'moyenne simple (primaire)'
                                  : 'moyenne pondérée par coefficients'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        if ((workflowStepFor(board) == 'pret' ||
                                workflowStepFor(board) == 'saisie') &&
                            _canDeliberate)
                          _FedButton(
                            label: 'Lancer la délibération',
                            icon: Icons.play_circle_outline,
                            busy: _working == 'run',
                            onPressed: !board.hasNotes || _working != null
                                ? null
                                : _openRunDialog,
                          ),
                        if (board.deliberation != null &&
                            board.deliberation!.pendingCases > 0 &&
                            _canDeliberate)
                          _FedButton(
                            label:
                                'Cas limites (${board.deliberation!.pendingCases})',
                            icon: Icons.gavel,
                            warn: true,
                            onPressed: _working != null
                                ? null
                                : () => setState(
                                    () => _casesOpen = !_casesOpen),
                          ),
                        if (board.deliberation?.status == 'IN_PROGRESS' &&
                            board.deliberation!.pendingCases == 0 &&
                            _canDeliberate)
                          _FedButton(
                            label: 'Clôturer',
                            icon: Icons.lock_outline,
                            indigo: true,
                            busy: _working == 'close',
                            onPressed: _working != null
                                ? null
                                : _closeDeliberation,
                          ),
                        if (board.deliberation?.status == 'COMPLETED' &&
                            _canPublish)
                          _FedButton(
                            label: 'Publier les résultats',
                            icon: Icons.verified_outlined,
                            success: true,
                            busy: _working == 'publish',
                            onPressed: _working != null
                                ? null
                                : _publishResults,
                          ),
                        if (workflowStepFor(board) == 'en_cours' ||
                            workflowStepFor(board) == 'cloturee' ||
                            workflowStepFor(board) == 'publiee')
                          _FedOutlineButton(
                            label: 'Liste PDF',
                            icon: Icons.picture_as_pdf_outlined,
                            busy: _working == 'pdf',
                            onPressed:
                                _working != null ? null : _downloadDeliberationPdf,
                          ),
                        if ((workflowStepFor(board) == 'cloturee' ||
                                workflowStepFor(board) == 'publiee' ||
                                board.examStatus == 'DELIBERATED') &&
                            _canDeliberate)
                          _FedButton(
                            label: 'Envoyer les relevés',
                            icon: Icons.send_outlined,
                            gold: true,
                            busy: _working == 'dispatch',
                            onPressed:
                                _working != null ? null : _dispatchReleves,
                          ),
                      ],
                    ),
                    // ── Distribution des relevés ────────────────────────
                    if (board.dispatchedCount > 0) ...<Widget>[
                      const SizedBox(height: 12),
                      _FedBanner(
                        '${board.dispatchedCount} relevé(s) déjà envoyé(s) à ${board.dispatchSchools} école(s)'
                        '${board.lastDispatchAt != null ? ' — dernier envoi le ${_fmtDateFr(board.lastDispatchAt)}' : ''}'
                        '. Un nouvel envoi actualise les documents (décisions à jour).',
                      ),
                    ],
                    // ── Aucune note saisie ──────────────────────────────
                    if (!board.hasNotes) ...<Widget>[
                      const SizedBox(height: 12),
                      _FedBanner(
                        "Aucune note saisie pour cette campagne — la saisie se fait dans le module Notes et Moyennes (onglet « Saisie des notes »), puis la délibération peut être lancée ici.",
                        tone: _BannerTone.warn,
                      ),
                    ],
                    if (_error != null) ...<Widget>[
                      const SizedBox(height: 12),
                      _FedBanner(_error!, tone: _BannerTone.error),
                    ],
                    if (_notice != null) ...<Widget>[
                      const SizedBox(height: 12),
                      _FedBanner(_notice!),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // ── Lien public de consultation (parents) ──────────────────
              if (board.examStatus == 'RESULTS_PUBLISHED' &&
                  board.publicLink?.token != null)
                _publicLinkCard(board),
              if (board.examStatus == 'RESULTS_PUBLISHED' &&
                  board.publicLink?.token == null &&
                  _canPublish) ...<Widget>[
                _FedCard(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          "Aucun lien de consultation parents pour cette publication — générez-en un pour permettre aux parents de vérifier les résultats par nom, numéro de table ou matricule.",
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _kNavy,
                              height: 1.4),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _FedButton(
                        label: 'Générer le lien',
                        busy: _working == 'link-create',
                        onPressed: _working != null
                            ? null
                            : () => _openLinkModal(create: true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // ── Panneau des cas limites ────────────────────────────────
              if (board.deliberation != null &&
                  _casesOpen &&
                  board.deliberation!.cases.isNotEmpty)
                _casesPanel(board),
              if (board.deliberation != null &&
                  _casesOpen &&
                  board.deliberation!.cases.isNotEmpty)
                const SizedBox(height: 12),
              // ── Deux tableaux (admissibles / ajournés) ─────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: _decisionTable(
                      title: 'Liste des admissibles',
                      tone: const Color(0xFFECFDF5),
                      titleColor: const Color(0xFF166534),
                      subtitle:
                          'Moyenne ≥ ${_fmtNote(board.rules.passMark)}/20 · ${board.admissibles} candidat(s)',
                      rows: admissibles,
                      search: _searchAdm,
                      onSearch: (String v) =>
                          setState(() => _searchAdm = v),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _decisionTable(
                      title: 'Candidats ajournés',
                      tone: const Color(0xFFFEF2F2),
                      titleColor: const Color(0xFFB91C1C),
                      subtitle:
                          "Sous le seuil d'admission (${_fmtNote(board.rules.passMark)}/20) — ${board.ajourneRows.length} candidat(s)"
                          '${board.enAttente > 0 ? ' dont ${board.enAttente} cas du jury' : ''}',
                      rows: ajournes,
                      search: _searchAjo,
                      onSearch: (String v) =>
                          setState(() => _searchAjo = v),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (_moduleTab == 'releves')
            _RelevesPanel(
              key: ValueKey<String>('delib-releves-$_examId'),
              repo: repo,
              examId: _examId!,
              examTag: selected?.label ?? selected?.examType ?? 'examen',
              onNeedDeliberation: () =>
                  setState(() => _moduleTab = 'deliberation'),
              deliberationReady: board?.deliberation != null,
            ),
        ],
      ],
    );
  }

  String workflowStepFor(_BoardData board) {
    final _BoardDeliberation? d = board.deliberation;
    if (board.examStatus == 'RESULTS_PUBLISHED' || d?.status == 'PUBLISHED') {
      return 'publiee';
    }
    if (d?.status == 'IN_PROGRESS') return 'en_cours';
    if (d?.status == 'COMPLETED') return 'cloturee';
    if (board.hasNotes) return 'pret';
    return 'saisie';
  }

  /// Carte du lien public de consultation (parents) — T26.
  Widget _publicLinkCard(_BoardData board) {
    final _BoardPublicLink link = board.publicLink!;
    final bool active = link.active;
    final Color bg =
        active ? const Color(0xFFEFF6FF).withValues(alpha: 0.7) : const Color(0xFFF8FAFC);
    final Color border = active ? const Color(0xFFBFDBFE) : const Color(0xFFE2E8F0);
    final String statusLabel =
        active ? 'Actif' : (link.revokedAt != null ? 'Révoqué' : 'Expiré');
    final String description = active
        ? "Actif — expire le ${_fmtDateFr(link.expiresAt)} (${_timeLeft(link.expiresAt) ?? '—'} restant). Les parents recherchent leur enfant par nom, numéro de table ou matricule."
        : link.revokedAt != null
            ? "Révoqué le ${_fmtDateFr(link.revokedAt)} — la page des parents est inaccessible. Générez un nouveau lien pour la rouvrir (nouveau token)."
            : "Expiré le ${_fmtDateFr(link.expiresAt)} — générez un nouveau lien pour rouvrir la consultation.";
    final String url = _publicResultUrl(link.token);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.link,
                  size: 18,
                  color: active ? _kNavy : _kSlate400),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'LIEN DE CONSULTATION DES RÉSULTATS — PARENTS',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: active ? _kNavy : _kSlate500),
                ),
              ),
              _FedChip(
                statusLabel,
                bg: active
                    ? const Color(0xFFDCFCE7)
                    : const Color(0xFFE2E8F0),
                fg: active
                    ? const Color(0xFF166534)
                    : const Color(0xFF475569),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(description,
              style: const TextStyle(
                  fontSize: 11, color: _kSlate600, height: 1.45)),
          const SizedBox(height: 10),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    url,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        color: _kNavy.withValues(alpha: 0.9)),
                  ),
                ),
                const SizedBox(width: 8),
                _FedOutlineButton(
                  label: _copiedLink ? 'Copié' : 'Copier',
                  icon: _copiedLink ? Icons.check : Icons.copy,
                  onPressed: active ? () => _copyLink(url) : null,
                ),
              ],
            ),
          ),
          if (_canPublish) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (active) ...<Widget>[
                  _FedOutlineButton(
                    label: 'Prolonger',
                    icon: Icons.schedule,
                    onPressed: _working != null
                        ? null
                        : () => _openLinkModal(create: false),
                  ),
                  _FedOutlineButton(
                    label: 'Révoquer maintenant',
                    icon: Icons.block,
                    color: const Color(0xFFDC2626),
                    borderColor: const Color(0xFFFECACA),
                    onPressed: _working != null
                        ? null
                        : () => _doRevokeLinkWithConfirm(),
                  ),
                ] else
                  _FedButton(
                    label: 'Générer un nouveau lien',
                    icon: Icons.refresh,
                    busy: _working == 'link-create',
                    onPressed: _working != null
                        ? null
                        : () => _openLinkModal(create: true),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _doRevokeLinkWithConfirm() async => _doRevokeLink();

  /// Panneau « Cas limites du jury » — mise à jour des cas.
  Widget _casesPanel(_BoardData board) {
    final _BoardDeliberation d = board.deliberation!;
    final double rescue = d.rescueMark ?? board.rules.rescueMark;
    final double pass = d.passMark ?? board.rules.passMark;
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _FedSectionTitle(
                  'Cas limites du jury',
                  subtitle:
                      "Moyennes comprises entre le seuil de rachat (${_fmtNote(rescue)}) et la moyenne d'admission (${_fmtNote(pass)}) — jury « ${d.juryName ?? '—'} »",
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _casesOpen = false),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.close, size: 16, color: _kSlate500),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final _BoardCase kase in d.cases)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: kase.decision == 'PENDING'
                    ? Colors.white
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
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
                            Text(kase.candidateName,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy)),
                            Text(kase.matricule.toUpperCase(),
                                style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: _kSlate400)),
                          ],
                        ),
                      ),
                      Text(
                        '${_fmtNote(kase.average)}/20',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFB45309)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(kase.reason,
                      style: const TextStyle(
                          fontSize: 10.5, color: _kSlate600, height: 1.4)),
                  if (kase.decision == 'PENDING') ...<Widget>[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _caseCtrl.putIfAbsent(
                          kase.id, () => TextEditingController()),
                      onChanged: (String v) =>
                          _caseComments[kase.id] = v,
                      style: const TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.w600),
                      decoration: InputDecoration(
                        hintText: 'Motif de la décision (optionnel)…',
                        hintStyle: const TextStyle(
                            fontSize: 11, color: Color(0xFFCBD5E1)),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 9),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                              color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(
                              color: _kNavy.withValues(alpha: 0.5)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_canDeliberate)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _FedButton(
                            label: 'Admettre',
                            icon: Icons.check_circle_outline,
                            success: true,
                            busy: _working == 'case-${kase.id}',
                            onPressed: _working != null
                                ? null
                                : () => _decideCase(kase, 'APPROVED'),
                          ),
                          _FedButton(
                            label: 'Ajourner',
                            icon: Icons.cancel_outlined,
                            danger: true,
                            busy: _working == 'case-${kase.id}',
                            onPressed: _working != null
                                ? null
                                : () => _decideCase(kase, 'REJECTED'),
                          ),
                        ],
                      )
                    else
                      const Text('EN ATTENTE',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: _kSlate400)),
                  ] else ...<Widget>[
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        _FedChip(
                          kase.decision == 'APPROVED'
                              ? 'Admis (jury)'
                              : 'Ajourné (jury)',
                          bg: kase.decision == 'APPROVED'
                              ? const Color(0xFFDCFCE7)
                              : const Color(0xFFFEE2E2),
                          fg: kase.decision == 'APPROVED'
                              ? const Color(0xFF166534)
                              : const Color(0xFFB91C1C),
                        ),
                        if (kase.comments != null &&
                            kase.comments!.isNotEmpty) ...<Widget>[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '« ${kase.comments} »',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontStyle: FontStyle.italic,
                                  color: _kSlate500.withValues(alpha: 0.9)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Tableau de décision (pattern Promotion & Redoublement Helm :
  /// matricule / nom prénom / moyenne / décision du jury).
  Widget _decisionTable({
    required String title,
    required Color tone,
    required Color titleColor,
    required String subtitle,
    required List<_BoardRow> rows,
    required String search,
    required ValueChanged<String> onSearch,
  }) {
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tone,
              border: Border(
                  bottom: BorderSide(
                      color: titleColor.withValues(alpha: 0.2))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title.toUpperCase(),
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: titleColor)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: titleColor.withValues(alpha: 0.85))),
                const SizedBox(height: 8),
                _FedSearchField(
                  hint: 'Rechercher…',
                  onChanged: onSearch,
                ),
              ],
            ),
          ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Text('Aucun candidat dans cette liste.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate400)),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: SingleChildScrollView(
                child: Column(
                  children: <Widget>[
                    for (int i = 0; i < rows.length; i++)
                      _boardRowTile(rows[i], i),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _boardRowTile(_BoardRow r, int idx) {
    final (String, Color, Color) pill = _decisionPill(r);
    final Color zebra = idx % 2 == 1 ? const Color(0xFFF8FAFC) : Colors.white;
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: zebra,
        border: const Border(
            bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 78,
            child: Text(
              r.matricule,
              style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w800,
                  color: _kSlate600),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(r.fullName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: _kNavy)),
                Text(
                  '${r.school}${r.releveDispatched ? ' · relevé envoyé' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: _kSlate400),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                r.moyenne == null ? '—' : _fmtNote(r.moyenne),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: r.moyenne == null
                      ? _kSlate400
                      : (r.moyenne! >= 10
                          ? const Color(0xFF16A34A)
                          : const Color(0xFFDC2626)),
                ),
              ),
              if (r.mention != null && r.mention!.isNotEmpty)
                Text(r.mention!.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w800,
                        color: _kSlate400)),
            ],
          ),
          const SizedBox(width: 8),
          _FedChip(pill.$1, bg: pill.$2, fg: pill.$3),
        ],
      ),
    );
  }
}

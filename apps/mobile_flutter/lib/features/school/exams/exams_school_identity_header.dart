import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
// 2026-12-16 — apiClientProvider vit dans auth_controller (comme les autres
//    onglets exams) : son absence cassait la compilation release.
import '../../../core/auth/auth_controller.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// EN-TÊTE D'IDENTITÉ ÉCOLE COMPLET — miroir STRICT du composant web
// `src/components/exams/SchoolIdentityHeader.tsx` (2026-11-23, exigence
// promoteur : « toutes les informations de l'école doivent figurer — les
// adresses mail et les contacts sont bien mentionnés dans Paramètres →
// Identité, pourtant tout n'apparaît pas »).
//
// Affiche l'identité COMPLÈTE telle que définie dans Paramètres → Identité :
// logo, nom, sigle, slogan (devise), localisation (adresse · ville ·
// département · pays) et contacts (téléphones 1/2, WhatsApp, email, site web).
//
// Résolution PAR NIVEAU (miroir useSchoolIdentityForLevel web) :
//   • Maternelle / Primaire / EN → profil GLOBAL (GET /settings/identity) ;
//   • Secondaire → profil « Identité école secondaire » (GET
//     /settings/identity/secondary → { configured, profile }) fusionné champ
//     à champ — chaque champ NON VIDE du secondaire remplace le champ global
//     (mergeSecondaryIdentity web, champ pour champ).
//
// Cache mémoire 12 h (miroir TTL localStorage web) — l'identité d'une école
// change rarement ; invalidé au redémarrage du processus.
// ═══════════════════════════════════════════════════════════════════════════

/// Champs affichés (miroir interface SchoolIdentity web).
class _SchoolIdentity {
  final String? schoolName;
  final String? schoolAcronym;
  final String? slogan;
  final String? logoUrl;
  final String? phonePrimary;
  final String? phoneSecondary;
  final String? whatsapp;
  final String? email;
  final String? address;
  final String? city;
  final String? department;
  final String? country;
  final String? website;

  const _SchoolIdentity({
    this.schoolName,
    this.schoolAcronym,
    this.slogan,
    this.logoUrl,
    this.phonePrimary,
    this.phoneSecondary,
    this.whatsapp,
    this.email,
    this.address,
    this.city,
    this.department,
    this.country,
    this.website,
  });

  static String? _str(dynamic v) {
    final String s = v?.toString() ?? '';
    return s.isEmpty ? null : s;
  }

  /// Mapping complet GET /settings/identity (miroir useSchoolIdentity.load web
  /// — AVANT, phonePrimary/phoneSecondary/whatsapp/email/site/ville/
  /// département/slogan n'étaient pas mappés du tout côté web ; on prend TOUT).
  factory _SchoolIdentity.fromJson(Map<String, dynamic> data) {
    return _SchoolIdentity(
      schoolName: _str(data['schoolName']),
      schoolAcronym: _str(data['schoolAcronym']),
      slogan: _str(data['slogan']),
      logoUrl: _str(data['logoUrl']),
      phonePrimary: _str(data['phonePrimary'] ?? data['phone']),
      phoneSecondary: _str(data['phoneSecondary']),
      whatsapp: _str(data['whatsapp']),
      email: _str(data['email']),
      address: _str(data['address']),
      city: _str(data['city']),
      department: _str(data['department']),
      country: _str(data['country']),
      website: _str(data['website']),
    );
  }

  /// Fusion champ à champ du profil secondaire (miroir mergeSecondaryIdentity
  /// web : chaque champ NON VIDE du secondaire remplace le champ global).
  _SchoolIdentity mergedWith(_SchoolIdentity? sec) {
    if (sec == null) return this;
    return _SchoolIdentity(
      schoolName: sec.schoolName ?? schoolName,
      schoolAcronym: sec.schoolAcronym ?? schoolAcronym,
      slogan: sec.slogan ?? slogan,
      logoUrl: sec.logoUrl ?? logoUrl,
      phonePrimary: sec.phonePrimary ?? phonePrimary,
      phoneSecondary: sec.phoneSecondary ?? phoneSecondary,
      whatsapp: sec.whatsapp ?? whatsapp,
      email: sec.email ?? email,
      address: sec.address ?? address,
      city: sec.city ?? city,
      department: sec.department ?? department,
      country: sec.country ?? country,
      website: sec.website ?? website,
    );
  }
}

/// Cache mémoire partagé (TTL 12 h — miroir web).
class _IdentityCache {
  static const Duration _ttl = Duration(hours: 12);
  static _SchoolIdentity? _global;
  static DateTime _globalAt = DateTime.fromMillisecondsSinceEpoch(0);
  static _SchoolIdentity? _secondary;
  static DateTime _secondaryAt = DateTime.fromMillisecondsSinceEpoch(0);

  static bool _fresh(DateTime at) => DateTime.now().difference(at) < _ttl;

  static _SchoolIdentity? get global =>
      _fresh(_globalAt) ? _global : null;
  static set global(_SchoolIdentity? v) {
    _global = v;
    _globalAt = DateTime.now();
  }

  static _SchoolIdentity? get secondary =>
      _fresh(_secondaryAt) ? _secondary : null;
  static set secondary(_SchoolIdentity? v) {
    _secondary = v;
    _secondaryAt = DateTime.now();
  }
}

class ExamSchoolIdentityHeader extends ConsumerStatefulWidget {
  const ExamSchoolIdentityHeader({
    super.key,
    required this.levelCode,
    this.isEN = false,
  });

  /// Code du niveau sélectionné à l'ÉTAPE 1 (ExamScope.levelCode) — le
  /// secondaire résout le profil « Identité école secondaire », les autres
  /// niveaux l'identité globale.
  final String levelCode;
  final bool isEN;

  @override
  ConsumerState<ExamSchoolIdentityHeader> createState() =>
      _ExamSchoolIdentityHeaderState();
}

class _ExamSchoolIdentityHeaderState
    extends ConsumerState<ExamSchoolIdentityHeader> {
  static final RegExp _secondaryRe =
      RegExp(r'SECOND', caseSensitive: false);

  bool get _isSecondary => _secondaryRe.hasMatch(widget.levelCode);

  _SchoolIdentity? _identity;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // Affichage instantané depuis le cache (miroir stale-while-revalidate web).
    if (_isSecondary) {
      _identity = _IdentityCache.secondary ?? _IdentityCache.global;
    } else {
      _identity = _IdentityCache.global;
    }
    _loading = _identity == null;
    _load();
  }

  Future<void> _load() async {
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      // 1) Profil global — GET /settings/identity (même source que le web
      //    /api/settings/identity → identityProfileService.getActiveProfile).
      _SchoolIdentity base =
          _IdentityCache.global ?? const _SchoolIdentity();
      final Response<dynamic> r1 = await dio
          .get<dynamic>('/settings/identity')
          .timeout(const Duration(seconds: 15));
      if (r1.data is Map<String, dynamic>) {
        base = _SchoolIdentity.fromJson(r1.data as Map<String, dynamic>);
        _IdentityCache.global = base;
      }
      // 2) Secondaire → profil dédié fusionné champ à champ.
      _SchoolIdentity effective = base;
      if (_isSecondary) {
        try {
          final Response<dynamic> r2 = await dio
              .get<dynamic>('/settings/identity/secondary')
              .timeout(const Duration(seconds: 15));
          final dynamic d = r2.data;
          if (d is Map<String, dynamic> &&
              d['configured'] == true &&
              d['profile'] is Map<String, dynamic>) {
            final _SchoolIdentity sec = _SchoolIdentity.fromJson(
                d['profile'] as Map<String, dynamic>);
            effective = base.mergedWith(sec);
            _IdentityCache.secondary = sec;
          }
        } catch (_) {
          // pas de profil secondaire configuré → identité globale (miroir web).
        }
      }
      if (!mounted) return;
      setState(() {
        _identity = effective;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      // Échec réseau : on garde le cache éventuel (miroir web — non bloquant).
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // miroir web : `if (!school) return null` — rien pendant le chargement ou
    // si l'identité est indisponible (jamais un bloc vide ni une erreur).
    if (_loading || _identity == null) return const SizedBox.shrink();
    final _SchoolIdentity s = _identity!;

    // Localisation : adresse · ville · département · pays (miroir web).
    final List<String> locationParts = <String>[
      if (s.address != null) s.address!,
      if (s.city != null) s.city!,
      if (s.department != null) s.department!,
      if (s.country != null) s.country!,
    ];
    final String location = locationParts.join(', ');

    // Contacts : Tél (1 · 2) · WhatsApp · Email · Site (miroir web).
    final String phones = <String>[
      if (s.phonePrimary != null) s.phonePrimary!,
      if (s.phoneSecondary != null) s.phoneSecondary!,
    ].join(' · ');
    final List<String> contacts = <String>[
      if (phones.isNotEmpty)
        widget.isEN ? 'Tel : $phones' : 'Tél : $phones',
      if (s.whatsapp != null) 'WhatsApp : ${s.whatsapp}',
      if (s.email != null) 'Email : ${s.email}',
      if (s.website != null)
        widget.isEN ? 'Web : ${s.website}' : 'Site : ${s.website}',
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC), // slate-50
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)), // slate-200
      ),
      child: Column(
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (s.logoUrl != null) ...<Widget>[
                SchoolLogoAvatar(logoUrl: s.logoUrl, size: 48, radius: 4),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${s.schoolName ?? (widget.isEN ? 'School' : 'École')}'
                      '${s.schoolAcronym != null ? ' (${s.schoolAcronym})' : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        height: 1.2,
                      ),
                    ),
                    if (s.slogan != null) ...<Widget>[
                      const SizedBox(height: 1),
                      Text(
                        s.slogan!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontStyle: FontStyle.italic,
                          color: Color(0xFF64748B),
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (location.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              location,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9.5, color: Color(0xFF64748B), height: 1.3),
            ),
          ],
          if (contacts.isNotEmpty) ...<Widget>[
            const SizedBox(height: 1),
            Text(
              contacts.join('   ·   '),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9.5, color: Color(0xFF475569), height: 1.3),
            ),
          ],
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// ⭐ FIX 2026-12-12 — `apiClientProvider` est défini dans auth_controller.dart
//    (commit 4e0639ca l'a utilisé sans l'importer → erreur de compilation).
import 'auth_controller.dart';
import '../api/api_client.dart';
import '../models/models.dart';
import '../storage/session_store.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CONTEXTE GLOBAL « ANNÉE SCOLAIRE » — transposition Flutter de
// `src/contexts/AcademicYearContext.tsx` de la web-app.
//
// ⭐ POURQUOI CE PROVIDER EXISTE (retour promoteur 2026-12-12) :
//    le web charge les années scolaires dès le montage du layout /app,
//    auto-sélectionne l'année ACTIVE (isActive) et l'injecte dans CHAQUE
//    requête via le header `x-academic-year-id` (intercepteur axios
//    client.ts). Le mobile n'avait AUCUN de ces trois mécanismes : chaque
//    module lisait `tenant.academicYearId` (souvent null — la réponse de
//    login SCHOOL ne contient pas l'année) puis retombait sur
//    `GET /academic-years/current` (cassé côté API) → « année scolaire non
//    sélectionnée » PARTOUT : tableau de pilotage, pédagogie, scolarité,
//    finances, examens…
//
//    Ce contrôleur restaure la chaîne complète du web :
//      1. SÉLECTION AUTOMATIQUE de l'année active du tenant ;
//      2. PERSISTANCE locale (SessionStore — miroir du localStorage web) ;
//      3. INJECTION du header `x-academic-year-id` sur toutes les requêtes
//         (ApiClient.academicYearHeaderId) ;
//      4. GÉNÉRATION incrémentée à chaque changement d'année pour que les
//         écrans rechargent leurs données (miroir
//         invalidateQueriesForYearChange du web).
//
//    Source de vérité : les MÊMES endpoints que le web BFF —
//      • GET /settings/academic-years        (liste, flag isActive)
//      • GET /settings/academic-years/active (année active, auto-créée par
//        le backend si aucune n'existe — AcademicYearSettingsService)
//
//    Graphe de dépendances sans cycle : ce fichier N'IMPORTE PAS
//    auth_controller.dart — le tenant est relu depuis SessionStore.
// ═══════════════════════════════════════════════════════════════════════════

/// Option du sélecteur d'année (miroir AcademicYear web : {id, name, isCurrent}).
class AcademicYearOption {
  final String id;
  final String name;
  final bool isActive;

  const AcademicYearOption({required this.id, required this.name, this.isActive = false});

  factory AcademicYearOption.fromJson(Map<String, dynamic> json) => AcademicYearOption(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? json['label'] ?? '').toString(),
        isActive: json['isActive'] == true,
      );
}

/// État global de l'année scolaire.
class AcademicYearState {
  final bool loading;
  final bool resolved; // une année a été déterminée (sel ou réseau)
  final String? yearId;
  final String? yearName;
  final List<AcademicYearOption> years;
  final int generation; // incrémenté à chaque changement d'année (reload modules)

  const AcademicYearState({
    this.loading = false,
    this.resolved = false,
    this.yearId,
    this.yearName,
    this.years = const <AcademicYearOption>[],
    this.generation = 0,
  });

  const AcademicYearState.initial()
      : this(
          loading: false,
          resolved: false,
          yearId: null,
          yearName: null,
          years: const <AcademicYearOption>[],
          generation: 0,
        );

  AcademicYearState copyWith({
    bool? loading,
    bool? resolved,
    String? yearId,
    String? yearName,
    List<AcademicYearOption>? years,
    int? generation,
  }) =>
      AcademicYearState(
        loading: loading ?? this.loading,
        resolved: resolved ?? this.resolved,
        yearId: yearId ?? this.yearId,
        yearName: yearName ?? this.yearName,
        years: years ?? this.years,
        generation: generation ?? this.generation,
      );
}

/// Contrôleur global — résolution de l'année scolaire active.
class AcademicYearController extends StateNotifier<AcademicYearState> {
  AcademicYearController(this._api, this._store) : super(const AcademicYearState.initial());

  final ApiClient _api;
  final SessionStore _store;

  /// Résolution en cours — sérialise TOUTES les demandes (resume, shells,
  /// ensureResolved, changement d'établissement) : un appel concurrent
  /// attend la fin du vol en cours puis RÉ-ÉVALUE (après un
  /// resetForTenantChange l'état est purgé → une nouvelle résolution part
  /// sur le bon tenant — jamais d'année de l'ANCIENNE école).
  Future<void>? _inFlight;

  // ─────────────────────────────────────────────────────────────────────────
  // Résolution — chaîne identique à l'effet d'auto-sélection du web :
  //   1. année persistée en session (retour à froid / hors ligne) ;
  //   2. année enrichie du tenant (réponse /auth/select-tenant promoteur) ;
  //   3. GET /settings/academic-years → l'année isActive (source du web) ;
  //   4. GET /settings/academic-years/active (secours, auto-création backend).
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> resolve({bool force = false}) async {
    // Sérialisation : attendre la résolution déjà en vol puis ré-évaluer.
    while (_inFlight != null) {
      try {
        await _inFlight;
      } catch (_) {
        // L'échec de la résolution en vol ne doit pas masquer la nôtre.
      }
    }
    if (state.resolved && !force) return;
    final Future<void> task = _doResolve(force);
    _inFlight = task;
    try {
      await task;
    } finally {
      _inFlight = null;
    }
  }

  Future<void> _doResolve(bool force) async {
    state = state.copyWith(loading: true);
    try {
      // 1) Année persistée localement (démarrage à froid, mode hors ligne).
      if (!force) {
        final ({String? id, String? name}) saved = await _store.readAcademicYear();
        final String? savedId = saved.id;
        if (savedId != null && savedId.isNotEmpty) {
          _apply(yearId: savedId, yearName: saved.name, persist: false);
          return;
        }
      }

      // 2) Année enrichie du tenant (select-tenant promoteur / login PATRONAT).
      final TenantYear? tenantYear = await _readTenantYear();
      if (tenantYear != null && tenantYear.id.isNotEmpty) {
        _apply(yearId: tenantYear.id, yearName: tenantYear.name, persist: true);
        return;
      }

      // 3) Liste officielle du tenant — MÊME endpoint que le web BFF.
      try {
        final Response<dynamic> res = await _api.dio.get<dynamic>('/settings/academic-years');
        final List<AcademicYearOption> options = _asMapList(res.data)
            .map(AcademicYearOption.fromJson)
            .where((AcademicYearOption o) => o.id.isNotEmpty)
            .toList();
        if (options.isNotEmpty) {
          final AcademicYearOption active = options.firstWhere(
            (AcademicYearOption o) => o.isActive,
            orElse: () => options.first,
          );
          state = state.copyWith(years: options);
          _apply(yearId: active.id, yearName: active.name, persist: true);
          return;
        }
      } catch (_) {/* secours ci-dessous */}

      // 4) Secours — l'endpoint « active » (auto-crée l'année courante côté
      //    backend si aucune n'existe encore).
      try {
        final Response<dynamic> res =
            await _api.dio.get<dynamic>('/settings/academic-years/active');
        final dynamic d = res.data;
        if (d is Map<String, dynamic>) {
          final String? id = d['id'] == null ? null : d['id'].toString();
          if (id != null && id.isNotEmpty) {
            _apply(yearId: id, yearName: (d['name'] ?? d['label'])?.toString(), persist: true);
            return;
          }
        }
      } catch (_) {/* année réellement indisponible — les écrans afficheront
                       leur état « année non sélectionnée », comme le web */}
    } finally {
      if (mounted && state.loading) {
        state = state.copyWith(loading: false);
      }
    }
  }

  /// Garantit une année résolue — À ATTENDRE avant tout chargement de
  /// données métier (dashboard, scolarité, pédagogie, finances, examens).
  Future<AcademicYearState> ensureResolved() async {
    if (!state.resolved) await resolve();
    return state;
  }

  /// Sélection manuelle (sélecteur d'année des en-têtes, miroir du
  /// sélecteur web) : persiste, met à jour le header global, incrémente
  /// la génération → les écrans qui écoutent rechargent leurs données.
  Future<void> setYear(String id, String? name) async {
    if (id.isEmpty) return;
    _apply(yearId: id, yearName: name, persist: true);
    state = state.copyWith(generation: state.generation + 1);
  }

  /// Amorce depuis GET /context/bootstrap (miroir TenantContext web qui
  /// renvoie l'année active) — adoptée seulement si rien n'est résolu.
  void absorbBootstrap(String? id, String? name) {
    if (state.resolved) return;
    if (id == null || id.isEmpty) return;
    _apply(yearId: id, yearName: name, persist: true);
  }

  /// Changement d'établissement / nouvelle connexion : PURGE de l'année
  /// précédente (jamais de mélange inter-écoles) puis ré-amorce éventuelle
  /// (l'année renvoyée à la racine de /auth/select-tenant).
  /// Fire-and-forget volontaire — les écrans attendent [ensureResolved].
  Future<void> resetForTenantChange({String? yearId, String? yearName}) async {
    if (yearId != null && yearId.isNotEmpty) {
      _apply(yearId: yearId, yearName: yearName, persist: true);
      state = state.copyWith(generation: state.generation + 1);
      return;
    }
    await _store.clearAcademicYear();
    ApiClient.academicYearHeaderId = null;
    state = AcademicYearState(generation: state.generation + 1, years: state.years);
    // Résolution immédiate en arrière-plan (les écrans await ensureResolved).
    unawaited(resolve());
  }

  /// Déconnexion — purge totale (session + header + état).
  Future<void> clear() async {
    await _store.clearAcademicYear();
    ApiClient.academicYearHeaderId = null;
    state = const AcademicYearState.initial();
  }

  void _apply({required String yearId, String? yearName, required bool persist}) {
    ApiClient.academicYearHeaderId = yearId;
    state = state.copyWith(
      resolved: true,
      loading: false,
      yearId: yearId,
      yearName: (yearName == null || yearName.isEmpty) ? state.yearName : yearName,
    );
    if (persist) {
      unawaited(_store.saveAcademicYear(yearId, yearName));
    }
  }

  Future<TenantYear?> _readTenantYear() async {
    final TenantModel? tenant = await _store.readTenant();
    if (tenant == null) return null;
    final String? id = tenant.academicYearId;
    if (id == null || id.isEmpty) return null;
    return TenantYear(id: id, name: tenant.academicYearName);
  }

  static List<Map<String, dynamic>> _asMapList(dynamic data) {
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? (data['data'] as List<dynamic>? ??
                data['items'] as List<dynamic>? ??
                const <dynamic>[])
            : const <dynamic>[]);
    return list
        .whereType<Map>()
        .map((Map<dynamic, dynamic> m) => m.cast<String, dynamic>())
        .toList();
  }
}

/// Année enrichie du tenant (lecture SessionStore — pas d'import auth).
class TenantYear {
  final String id;
  final String? name;
  const TenantYear({required this.id, this.name});
}

// ── Provider global ──────────────────────────────────────────────────────────

final StateNotifierProvider<AcademicYearController, AcademicYearState>
    academicYearProvider =
    StateNotifierProvider<AcademicYearController, AcademicYearState>(
        (Ref ref) => AcademicYearController(
              ref.watch(apiClientProvider),
              ref.watch(sessionStoreProvider),
            ));

/// Meilleur ID d'année connu : contexte global d'abord, puis l'année
/// enrichie du tenant passé par l'appelant (helper des modules — évite
/// tout cycle d'import avec auth_controller.dart).
String? bestEffortYearId(AcademicYearState ys, String? tenantYearId) {
  if (ys.yearId != null && ys.yearId!.isNotEmpty) return ys.yearId;
  return tenantYearId;
}

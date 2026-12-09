import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/user_scope.dart';

// ═══════════════════════════════════════════════════════════════════════════
// i18n mobile — transposition du mécanisme web `useL` (lib/i18n/bilingual.ts).
//
// RÈGLE (parité web I18nContext) : la langue UI est imposée par le PROFIL
// serveur. AccessScopeService renvoie locale='en' UNIQUEMENT pour un compte
// mono-piste anglophone ; sinon 'fr'. Les comptes transverses (promoteur,
// plateforme) restent en français (comportement historique) et gardent le
// basculement côté web uniquement.
//
// Usage dans un écran ConsumerWidget :
//   final HelmL l = helmL(ref.watch(helmIsEnglishProvider));
//   Text(l('Tableau de bord', 'Dashboard')),
// ═══════════════════════════════════════════════════════════════════════════

/// true si l'interface doit s'afficher en ANGLAIS (profil serveur mono-piste EN).
final Provider<bool> helmIsEnglishProvider = Provider<bool>((Ref ref) {
  final UserScope? scope = ref.watch(userScopeProvider);
  return scope?.locale == 'en';
});

/// Fonction de traduction L(fr, en) — même signature que useL() du web.
typedef HelmL = String Function(String fr, String en);

/// Construit la fonction de traduction à partir du booléen « anglais ».
HelmL helmL(bool isEnglish) =>
    (String fr, String en) => isEnglish ? en : fr;

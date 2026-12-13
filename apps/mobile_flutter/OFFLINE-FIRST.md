# Academia Helm — Mode OFFLINE-FIRST de l'application mobile Flutter

> Vérifié et complété le 2026-12-13 (build 1.0.56+64) — miroir strict de
> l'implémentation web (`apps/web-app/src/lib/offline/*`, V17/V18).

## Principe non négociable (identique au web)

« **Le client peut TOUT faire offline. Le serveur consolide et valide.
PostgreSQL est la source de vérité finale.** »

Parcours attendu :
1. **Première connexion** : internet OBLIGATOIRE (login + bootstrap).
2. **Ensuite** : plus JAMAIS besoin d'internet pour ouvrir l'app, consulter
   toutes les données déjà chargées et faire toutes les opérations.
3. Tout s'enregistre en local (SQLite), puis **se synchronise
   automatiquement** dès que la connexion revient.

## Architecture (miroir web ↔ mobile)

| Web | Flutter mobile | Rôle |
|---|---|---|
| `local-db.service.ts` (IndexedDB) | `core/offline/local_db.dart` (sqflite) | 4 stores : `outbox_events`, `sync_state`, `data_cache`, `response_cache` |
| `network-detection.service.ts` | `core/offline/network_service.dart` | connectivity_plus + ping serveur 30 s (captive portal = offline) |
| `outbox.service.ts` | `core/offline/outbox_service.dart` | file d'écritures PENDING → SENT → ACKNOWLEDGED (+ FAILED/CONFLICT), priorités, MERGE_FIELDS pour les entités critiques |
| `sync-engine.service.ts` | `core/offline/sync_engine.dart` | PUSH : replay HTTP exact des mutations + batch `/sync/push` ; PULL : delta `/sync/pull` ; BOOTSTRAP : tables essentielles |
| `offline-fetch.ts` (V17) | `core/api/api_client.dart` | GET : cache-first staleTime 5 min ; hors ligne : cache périmé servi « mieux que rien » + cascade stores entités |
| `offline-business.service.ts` (V18 write-through) | `core/api/api_client.dart` `_queueMutation` | écriture locale `_isDirty` immédiate + événement outbox |
| `mergePendingEntities` (V18) | `core/api/api_client.dart` `_mergePendingForUrl` | les écritures en attente fusionnent dans les listes servies ; les `_deleted` en sont retirées |
| `invalidateResponseCacheFamily` | `local_db.invalidateResponseFamily` + `offline_url.dart` | famille = chemin amputé des segments UUID / verbes d'action |
| `sync-worker` + `sync-ui-context` | `core/offline/offline_controller.dart` | auto-sync au retour du réseau + cycle 4 min si écritures en attente ; pastille de sync |

Session (parité « comme WhatsApp ») : la reprise à froid tente un refresh ;
réseau absent / 5xx → `offline-kept` → session locale conservée, l'utilisateur
entre directement dans l'app. La déconnexion reste un geste volontaire.

## Ce que fait l'app dans chaque situation

| Situation | Comportement |
|---|---|
| GET en ligne, ressource visitée ≤ 5 min | servie INSTANTANÉMENT du cache (staleTime) |
| GET en ligne, cache périmé | réseau → la réponse re-cache |
| GET hors ligne | **court-circuit instantané** : cache servi y compris PÉRIMÉ (jamais supprimé à la lecture) → sinon cascade `data_cache` (bootstrap/pull) → sinon erreur immédiate (aucune attente de 30 s) |
| Écriture hors ligne | mise en file OUTBOX (replay HTTP exact : endpoint réel, validation DTO, effets de bord) + copie locale `_isDirty` **visible immédiatement dans les listes** ; message « Action enregistrée hors ligne… » (succès local, pas une erreur) |
| Retour du réseau | sync immédiate : push (replay) → pull (delta) → caches GET de la famille invalidés ; cycle 4 min tant que la file n'est pas vide |
| Replay d'une création | l'ID local est réconcilié avec l'ID serveur (copie locale purgée, la vérité arrive au pull) |
| Déconnexion | purge locale complète (`wipeAll`), comme le web |

## Garde-fous hérités du web (et améliorations mobiles)

- Dédoublonnage : une écriture identique déjà en file n'est pas dupliquée.
- Échecs TRANSITOIRES (réseau/5xx) re-filés ≤ 7 jours ; refus MÉTIER (4xx)
  marqués FAILED définitifs avec message.
- Purge de l'outbox à chaque sync (ACKNOWLEDGED, SENT orphelins, FAILED
  épuisés, CONFLICT > 48 h) — parité `clearStaleEvents` web.
- ⭐ **Amélioration mobile** : les PENDING ne sont **JAMAIS purgés** (le web
  supprime les PENDING > 24 h — son auto-sync-trigger documente le risque de
  perte de données). Une école coupée du réseau un week-end entier est le cas
  NORMAL de l'adoption : ses écritures de samedi partent lundi. Le replay est
  idempotent (local_id côté backend) → aucun doublon possible.
- `noOutbox: true` pour les flux où un replay n'a pas de sens (EduMaster
  parse/fill) ; uploads multipart jamais mis en file ; `/auth/*`, `/sync/*`,
  `/health` jamais cachés ni mis en file.

## Protocole de test manuel (recommandé avant livraison)

1. **Amorçage** : connexion internet ON → se connecter (promoteur/enseignant)
   → naviguer dans les modules principaux (élèves, finance, pédagogie…) →
   vérifier que la pastille de sync est au vert.
2. **Mode avion** : activer le mode avion → fermer l'app → rouvrir :
   - la session est conservée (aucun login demandé) ;
   - les listes s'affichent (données locales) ;
   - créer/modifier/supprimer (élève, paiement, note…) → message
     « enregistrée hors ligne », l'élément apparaît dans la liste, la pastille
     affiche le nombre d'écritures en attente ;
   - les données restent visibles même après 1 h hors ligne (cache périmé
     servi — jamais d'erreur réseau bloquante).
3. **Retour du réseau** : désactiver le mode avion → la pastille déclenche la
   sync automatiquement → les écritures partent → vérifier sur la version web
   que les données sont bien en base.
4. **Conflit** : modifier la même donnée sur le web pendant que le mobile est
   hors ligne, puis resynchroniser — LAST_WRITE_WINS (ou MERGE_FIELDS pour
   finances/notes/présences) : pas de blocage, pas de perte silencieuse.

## Limites connues (parité web assumée)

- Le bootstrap télécharge les tables ESSENTIELLES ; une page jamais visitée en
  ligne et dont la table n'est pas dans la whitelist affichera une liste vide
  hors ligne (miroir web : retour `[]`).

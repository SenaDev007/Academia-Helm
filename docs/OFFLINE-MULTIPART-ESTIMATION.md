# Chiffrage — Offline & uploads multipart (mobile Flutter)

> Demande : « Offline : uploads multipart toujours exclus de la file (pièces
> jointes échouent hors ligne) — correction plus lourde, à chiffrer. »
> Conclusion après analyse du code : **le périmètre réel est bien plus petit que
> craint** — l'upload critique (photos élèves) n'est PAS multipart et est déjà
> couvert par la file offline.

## 1. Ce que l'analyse du code a établi (vérifié, fichier par fichier)

### Architecture offline existante (`core/offline/` + `core/api/api_client.dart`)
- **Cache GET** hors ligne (local_db) + bandeau OfflineBanner sur les 4 shells.
- **File d'écritures (outbox)** : tout POST/PATCH/DELETE en JSON est sérialisé
  (`request: {url, method, body}`) avec dédoublonnage, priorités (finances/notes
  d'abord), 10 retries, replay exact à la reconnexion (`sync_engine.dart`).
- **Exclusion explicite** : `api_client.dart:170` — `!(opts.data is FormData)`
  → les multipart ne sont pas mis en file.

### Le point qui change tout : les uploads critiques ne sont pas multipart
| Upload | Mécanisme réel | Offline ? |
| --- | --- | --- |
| **Photo d'identité élève** (`students_repository.dart:563`, POST `/students/:id/upload-photo`) | `{photoDataUrl}` **base64 en JSON** — même contrat que le web | ✅ **Déjà mis en file** par l'outbox (JSON) |
| Import Excel élèves (wizard Inscriptions) | JSON (rows encodées) | ✅ Déjà couvert |
| Documents/pieces via data URL | JSON base64 | ✅ Déjà couvert |
| **Avatar utilisateur** (`profile_sheet.dart:110`, POST `/users/me/avatar`) | **FormData multipart** (MultipartFile.fromFile) | ❌ Non mis en file (l'unique cas réel de l'app) |
| RH / Examens / Finance | **aucun multipart** (grep = 0) | — rien à faire |

## 2. Conclusion et recommandation

1. **Aucune regression fonctionnelle critique** : tous les uploads « métier »
   (photos élèves, documents en data URL, imports) passent déjà par la file.
   Le seul trou = l'avatar personnel (non bloquant, recréable à la reconnexion).
2. **Recommandation immédiate (0 j-h)** : ne rien changer — l'avatar hors ligne
   affiche déjà l'erreur réseau et peut être repoussé. Documenter le
   comportement (fait par ce document).
3. **Rendre l'avatar offline-capable (option légère, ~0,5 j-h)** : au lieu de
   multipart, envoyer `{avatarDataUrl}` en JSON comme les photos élèves —
   nécessite un petit ajustement serveur (`/users/me/avatar` accepte aussi un
   data URL) + mobile. Bénéfice : cohérence du contrat, file automatique.
4. **File multipart générique (option future-proof, 2 à 3 j-h)** : à NE faire
   que si de vrais uploads de fichiers arrivent (RH pièces jointes, documents
   lourds). Conception :
   - `api_client.dart` : `_queueMultipart(opts)` — copier chaque fichier source
     dans un dossier de staging, sérialiser `{url, method, fields, files:[…]}`
     dans l'outbox (discriminant `kind: 'multipart'`) ; ~150 lignes.
   - `sync_engine.dart` : replay qui reconstruit le FormData depuis le staging,
     purge les fichiers au succès ; ~120 lignes.
   - `outbox_service.dart` : quotas (20 Mo/fichier, 200 Mo total) + GC des
     fichiers orphelins au démarrage ; ~80 lignes.
   - UI : badge « uploads en attente » dans l'OfflineBanner ; ~30 lignes.
   - **Phase serveur recommandée** : en-tête `Idempotency-Key` + garde Nest
     anti-doublon (replay après timeout dont le POST avait pourtant réussi) ;
     ~100 lignes + table. Sinon risque rare de doublon de document.
   - Tests : unitaires staging/replay + 2 smokes appareil (avion → reconnexion).

## 3. Décision suggérée

| Option | Effort | Quand |
| --- | --- | --- |
| Rien (statu quo documenté) | 0 j-h | Suffisant tant qu'aucun upload fichier métier n'existe |
| Avatar en data URL | ~0,5 j-h | Si le promoteur veut la parité complète immédiatement |
| File multipart générique | 2–3 j-h (+0,5 j-h serveur idempotence) | Avant l'introduction d'uploads RH/documents lourds |

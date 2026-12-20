# Audit coût Neon — Academia Helm (10/11/2026)

> **Problème** : facture Neon $158 sur 3 mois. Le compute AcademiaHelm reste
> éveillé 24h/24 — l'exigence produit est : *sans utilisateur, la base dort
> (≤ 5 min d'inactivité max)*.

## 1. Preuve chiffrée (pg_stat_statements, cumulé)

Extension installée le 10/11/2026. Les **5 requêtes les plus appelées de toute
la base étaient des pollers internes, pas des utilisateurs** :

| Requête | Appels cumulés | Cadence d'origine | Coût |
|---|---:|---|---|
| `SELECT * FROM scheduled_emails … PENDING` | **23 208** | `@Cron(EVERY_MINUTE)` | réveil permanent |
| `UPDATE community_scheduled_posts … SENDING` | **20 660** | `@Interval(30 s)` | réveil permanent |
| `SELECT … FROM community_scheduled_posts …` | **20 660** | `@Interval(30 s)` | réveil permanent |
| `SELECT 1` | **20 618** | `/health` × Railway 30 s + keepalives 4 min | réveil permanent |
| `SELECT … FROM chat_scheduled_messages …` | **10 334** | `@Interval(60 s)` | réveil permanent |

Temps d'exécution moyens : **0,01–0,03 ms** — ces requêtes ne font rien
d'utile ; leur seul effet est de **resetter le timer d'autosuspend de Neon**
(5 min). Résultat : compute jamais suspendu → ~0,25 CU facturées 24h/24
(≈ $19/mois × le pic d'autoscale pendant les heures d'école → la trajectoire
$50-65/mois constatée).

Mesure live du 10/11 14h00-14h18 : transactions externes toutes les ~30 s
sans aucun utilisateur connecté — **le pingeur était toujours actif en
production**, alors même que des correctifs (2d2b0d5, 4b2d12d — 03/11) étaient
poussés sur GitHub : **Railway n'a apparemment jamais déployé ces commits**
(vérifier Deploy logs / auto-déploy ON).

## 2. Correctifs (commit 970c148)

| # | Fichier | Avant | Après |
|---|---|---|---|
| 1 | `main.ts` | keep-alive `SELECT 1` / 4 min | SUPPRIMÉ |
| 2 | `prisma.service.ts` | 2ᵉ keepalive 4 min | SUPPRIMÉ (warmup boot conservé : 1 requête/déploiement) |
| 3 | `health.controller.ts` | `/health` = `SELECT 1` (Railway interroge toutes les 30 s) | liveness process pur + `/health/db` diagnostic ponctuel |
| 4 | `chat.service.ts` | `@Interval(60 s)` | timers in-process à la création + balayage 6 h |
| 5 | `community-scheduled-dispatcher.ts` | `@Interval(30 s)` | idem + `notifyScheduledChanged()` branché sur création/modif admin |
| 6 | `scheduled-email-dispatcher.service.ts` | `@Cron(EVERY_MINUTE)` | idem + controller notifie à création/annulation/suppression |
| 7 | `finance/auto-recovery.service.ts` | `0 * * * *` (24 réveils/jour) | `0 7,12,17 * * *` (3×/jour, heures d'école) |

**Principe** : les tâches différées (posts programmés, messages programmés,
emails programmés) sont désormais **armées en mémoire** (setTimeout) à leur
création — publication/envoi toujours à l'heure exacte — avec un balayage
anti-crash 4×/jour (00/06/12/18) et un rattrapage au boot. **Aucune requête
périodique < 6 h ne touche plus la base.**

## 3. Comportement attendu après déploiement

- Dernière requête → Neon suspend le compute **≤ 5 min** après.
- 1ʳᵉ requête utilisateur → réveil ~500 ms (couvert par timeouts 30 s +
  retry Prisma + warmup login front).
- Trafic de fond restant : ~15-20 requêtes/jour (crons métier + balayages)
  ≈ 1-2 h de compute/jour → **coût projeté ≈ $3-8/mois** (vs ~$50-65).

## 4. Actions restantes (humaines)

1. **Vérifier le déploiement Railway** de `970c148` — l'auto-déploy du 03/11
   n'a visiblement jamais eu lieu (les pings 30 s continuaient le 10/11).
   Ouvrir Railway > service api > Deployments : si le dernier déploiement
   date d'avant le 03/11, déployer manuellement (ou réactiver l'auto-déploy).
2. Vérifier l'**autosuspend** dans la console Neon (compute AcademiaHelm >
   Suspend after inactivity = 5 min — défaut). Ne PAS activer « always on ».
3. **Rotation des credentials** : le mot de passe Neon et le token GitHub ont
   circulé en clair → `neondb_owner` reset password + révoquer/régénérer le
   token GitHub + mettre à jour les variables Railway/Vercel.
4. Si des monitors externes (UptimeRobot, cron-job.org…) pointent une route
   DB : les retirer ou les réserver à `/health` (statique depuis le fix 3).

---

## 5. Audit live du 13/11/2026 — le pingeur IDENTIFIÉ, preuve à la seconde près

> Contexte utilisateur : « aucun utilisateur connecté, aucune école, pourtant
> la dernière activité du compute est il y a 6 minutes. »

### 5.1 Preuves live (surveillance pg_stat_statements à 2 s pendant 10 min)

Sans AUCUN utilisateur ni connexion externe visible (pg_stat_activity ne montre
que les moniteurs internes Neon : pgbouncer, vm-monitor, compute_ctl) :

| Poller | Cadence mesurée | Alignement horloge | Version du code |
|---|---|---|---|
| `scheduled_emails … scheduled_at <= NOW()` | **2 appels/min** | à :02-:03 de chaque minute | `@Cron(EVERY_MINUTE)` × **2 process** |
| `community_scheduled_posts` (SELECT + UPDATE) | 1 appel / 30 s | à :18/:48 | `@Interval(30000)` |
| `chat_scheduled_messages` (SELECT) | 1 appel / 60 s | à :47 | `@Interval(60000)` |

### 5.2 Décomposition mathématique — DEUX process distincts

Compteurs cumulés du 10/11 14h18 → 13/11 09h33 (67,25 h) :

- `scheduled_emails` : **+4 138 appels = 61,5/h = exactement 1 appel/59 s en
  continu** — même pendant que community (+204) et chat (+102) étaient quasi
  silencieux.
- +204 community = 2 appels/min × **1,7 h** ; +102 chat = 1 appel/min × 1,7 h.
  1,7 h = **exactement l'uptime du process Railway** (`/health` → uptime
  6 178 s au 13/11 09:33, soit un restart à 07:53 UTC).

Décomposition qui colle au compt près :
- **Process A** (identité à confirmer) : cron emails 1/min, **en continu depuis
  ≥ 10/11**, connecté DIRECTEMENT à Neon (pas via l'API Railway, qui était
  injoignable/arrêtée pendant cette période) → ~4 035 appels.
- **Process B** = l'API Railway (restart 07:53) : emails 1/min + community
  30 s + chat 60 s → ~103 + 204 + 102 appels.
- Total ≈ 4 138 appels observés ✓ (le vieux dispatcher appelle la requête
  1×/tick — vérifié dans le code — donc le « +2/min » ne peut être qu'un
  doublon de process).

### 5.3 Localisation de l'hébergeur + datation du code déployé

- `api.academiahelm.com` → Cloudflare → **Railway** (en-têtes `x-railway-edge:
  hkg1`, `x-railway-request-id`, rate-limits Railway). Domaine custom —
  l'ancienne URL `academia-helm-api-production.up.railway.app` renvoie 404.
- Empreintes de version sur la prod :
  - `/` → `{status, message, timestamp}` et `/health` → `{status, uptime,
    timestamp}` (AppController — présent dans toutes les versions) ;
  - `/api/ready` → 200 `SELECT 1` (AppController) ;
  - **`/api/health/db` → 404** : endpoint ajouté par 970c148 (10/11) absent
    → **le code déployé est antérieur au 10/11** ;
  - cadences 30 s / 60 s / 1 min alignées horloge = valeurs d'avant le 03/11
    → **le build déployé est antérieur au 03/11**.
- Conclusion : **les correctifs 2d2b0d5, 4b2d12d (03/11) et 970c148 (10/11)
  n'ont JAMAIS été déployés sur Railway.** L'auto-déploy est éteint, cassé ou
  pointe sur une autre branche/source.
- Web-app vérifié en ligne (`academiahelm.com` GET 200, `www` 200,
  `admin` 307, `saisiemaster` 200) — mais un HEAD sur le domaine racine a
  renvoyé `402 x-vercel-error: DEPLOYMENT_DISABLED` (anomalie transitoire à
  surveiller).
- Les 3 autres repos (YEHI-OR-Tech, Medihelm, Mouvement-Christ-Libere) ont
  été vérifiés : ils utilisent leurs propres bases Neon (ep-cold-sun /
  ep-rapid-leaf) — **aucun ne touche AcademiaHelm**.

### 5.4 Qui est le Process A ? (à confirmer côté utilisateur)

Le process A exécute le vieux cron emails (1 requête `findPendingDue`/min) en
direct sur la base, SANS passer par l'API Railway. Candidats à vérifier dans
l'ordre :

1. **Un 2ᵉ service Railway oublié** dans le même projet (ancien service
   « academia-helm-api », worker, cron job, service arrêté-redémarré) ;
2. **Un conteneur docker-compose.prod** sur un VPS avec un vieux checkout ;
3. **Une machine locale** (serveur/laptop) qui fait tourner l'api-server en
   continu avec un checkout antérieur au 03/11 (npm run start:dev oublié) ;
4. Un job planifié externe (cron système, GitHub Action impossible < 5 min,
   script maison `check-*.js` en boucle).

Test discriminant après redéploiement de l'API : si `scheduled_emails` continue
 de grimper 1×/min → Process A est toujours vivant → le chasser ci-dessus.

### 5.5 Actions immédiates (ordre strict)

1. **Railway > projet Academia Helm > service API > Deployments** : constater
   la date du dernier déploiement réussi (attendu : avant le 03/11). Puis
   **Deploy depuis main@6824fc8** et activer l'auto-déploy GitHub
   (Settings > Source > branche main) — sinon tout futur fix restera ignoré.
2. Vérifier la **liste de TOUS les services** du projet Railway (y compris
   arrêtés) pour trouver le process A ; sinon VPS (docker ps) / machine locale.
3. Console Neon > compute AcademiaHelm > **Suspend after inactivity = 5 min**
   (pas « always on »).
4. Après déploiement : lancer `python3 scripts/neon-verify-sleep.py` (10 min
   de surveillance) — verdict automatique ; la console Neon doit ensuite
   montrer le compute **suspended** entre les rafales 6 h.
5. **Rotation des credentials** (toujours pas faite) : mot de passe
   `neondb_owner` + token GitHub + variables Railway/Vercel.

### 5.6 Projection de coût après correctif déployé

Trafic de fond restant : balayages 6 h (00/06/12/18) + crons quotidiens
(~10/j) + auto-recovery 3×/j + helm-connect 6 h + cron Vercel 1×/j
≈ 20 réveils courts/jour → **~$5-10/mois** attendu (vs ~$50-65 mesurés,
et la trajectoire $158/3 mois).

---

## 6. Vérification post-redéploiement du 13/11 (10:38–11:04 UTC) — Process B MORT, Process A TOUJOURS VIVANT

> Contexte : l'utilisateur a déployé main@c2d2715 sur Railway à ~10:10 UTC.

### 6.1 Process B (l'API Railway) : ÉLIMINÉ ✅
- Empreintes du nouveau build : `/health` uptime ≈ 28 min au 10:38 UTC
  (restart ≈ 10:10), et `/api/health/db` → **401** (l'endpoint v3 du 10/11
  existe ; l'ancien build répondait 404).
- Surveillance 12 min (`scripts/neon-verify-sleep.py`, échantillon 2 s) :
  **zéro** saut community (30 s) et **zéro** saut chat (60 s) — les pollers
  pré-03/11 ont disparu avec l'ancien build. Le redéploiement a fait son
  office.

### 6.2 Process A : TOUJOURS ACTIF — preuves à l'appel près ❌
- 12 min : `SELECT * FROM scheduled_emails WHERE status='PENDING' …
  LIMIT 50` (findPendingDue) **+12 appels = 1/min pile**, aligné horloge
  (:00-:02), **sans interruption pendant le redéploiement de 10:10** →
  il n'est PAS hébergé par le service API Railway.
- Ré-échantillon 2 min après le piège : +2 appels (:02, :03) → inchangé.
- Empreinte complète (delta `pg_stat_statements` sur 4 min) : Process A
  n'exécute **QUE findPendingDue** — aucun keepalive `SELECT 1`, aucune
  autre requête applicative → ce n'est PAS une instance complète de
  l'api-server (elle montrerait aussi community 30 s / chat 60 s, présents
  dans le code depuis ≥ 01/10). C'est un **runner emails-only** (build
  très ancien ou script dédié) qui vit ailleurs.

### 6.3 Piège à verrou — identité de la session (scripts/neon-hunt-process-a.py)
Méthode : `LOCK TABLE scheduled_emails IN ACCESS EXCLUSIVE MODE` tenu
160 s puis ROLLBACK (aucune école connectée → zéro dommage ; sweeps 6 h
aux heures 00/06/12/18 → hors fenêtre).
- Au tick 10:57:00, la session de Process A **bloque** (wait_event
  `Lock/relation`) : `usename=neondb_owner`, via **pgbouncer**
  (client_addr = ::1 → l'IP réelle du client est masquée par le pooler),
  requête bloquée = findPendingDue exact.
- Conclusion : l'hôte ne peut pas être identifié depuis le SQL. La chasse
  doit se faire côté infra, ou l'éradication par rotation du mot de passe.

### 6.4 Éradication définitive (ordre strict)
1. **Option chasse (5-10 min, côté utilisateur)** : Railway → projet →
   TOUS les services (y compris Cron Jobs et services arrêtés) : chercher
   un worker emails / une vieille API ; sinon VPS (`docker ps`) ; sinon
   machines locales (`pm2 list`, Task Scheduler, vieux terminal
   `npm run start:dev` oublié).
2. **Option rotation — RECOMMANDÉE (et de toute façon OBLIGATOIRE : le mot
   de passe a circulé en clair)** : console Neon → rôle `neondb_owner` →
   Reset password (le nouveau mot de passe ne doit JAMAIS transiter en
   chat) ; coller le nouveau `DATABASE_URL` dans les variables Railway
   (service API) et Vercel ; redéployer. **Process A meurt à son tick
   suivant** (auth 28P01), où qu'il vive. Plateforme sans utilisateur →
   downtime de quelques minutes seulement.
3. **Après le kill — preuve d'acceptation** : relancer
   `NEON_PWD=… python3 scripts/neon-verify-sleep.py 10` (attendu : AUCUN
   tick) puis `NEON_PWD=… python3 scripts/neon-verify-suspend.py 8`
   (attendu : `SUSPENDED` — le postmaster redémarre pendant les 8 min de
   silence, preuve du scale-to-zero) → critère atteint : *sans utilisateur,
   la base dort ≤ 5 min*. Coût attendu ensuite : **~$5-10/mois**.

---

## 7. Audit sommeil du 20/12/2026 — le worker WhatsApp et 2 relances horaires réveillent tout

> Contexte utilisateur : « mode sommeil activé côté Railway ET côté Neon, personne
> connecté, pourtant le backend et la base ne dorment pas ». Sondage exhaustif du
> code (arbre e7a6e987) — tout ce qui programme une tâche, boucle, cron ou
> healthcheck a été passé en revue (24 fichiers côté API + web + mobiles + VPS).

### 7.1 Coupables identifiés (tous introduits APRÈS l'audit du 13/11)

| # | Fichier | Mécanisme | Réveils/jour | Verdict |
|---|---|---|---|---|
| 1 | `communication/services/whatsapp-worker.service.ts` | `setInterval(drain, 2 000)` — findMany `whatsapp_logs QUEUED` **toutes les 2 s, même file vide** | **43 200** | 🔴 réveil PERMANENT — autosuspend 5 min jamais atteint |
| 2 | `billing/services/subscription-lifecycle.service.ts` | `@Cron(EVERY_HOUR)` — runDailyCheck chaque heure | 24 | 🟠 ~2 h de compute éveillé/jour sans utilisateur |
| 3 | `docker-compose.prod.yml` (VPS) | healthcheck `curl /api/ready` toutes les 10 s → `SELECT 1` | 8 640 | 🟠 permanent SI ce stack tourne avec l'URL Neon prod |

Le coupable n°1 est l'élément « rentré » avec l'implémentation WhatsApp Cloud
décembre 2026 : l'ancien audit (§2-§6) avait éradiqué tous les pollers < 6 h,
le worker WhatsApp les a fait revenir en pire (2 s contre 30 s à l'époque).

### 7.2 Ce qui a été vérifié SAIN (aucune action requise)

- `main.ts` : timers = tâches boot one-shot (ensure-tables, ANALYZE, bootstrap
  communauté…) + moniteur mémoire 10 min **in-memory** (zéro SQL, zéro réseau) ;
  aucun self-ping/keep-alive HTTP.
- `prisma.service.ts` : warmup boot uniquement (1 requête/déploiement) ;
  keepalives 4 min toujours supprimés (fix 03/11 intact).
- `/health` (Railway healthcheck) : liveness pure, zéro SQL (fix intact) ;
  `/api/ready` (SELECT 1) n'est plus pingé par aucune config du dépôt après fix n°3.
- Dispatchers programmatifs (emails, chat, community, school-email) : timers
  in-process + balayage 4×/jour (fix 970c148 intact, vérifié dans l'arbre).
- Crons métier quotidiens : compta 8 h, recovery-reminder 2 h, closure 23 h 59,
  auto-recovery 3×/jour, RH 7 h, billing 9 h, drafts 2 h, rollovers 2 h/2 h 05,
  Federis minuit, SaisieMaster 4×/jour — ~10-15 réveils courts/jour, attendus.
- `helm-connect-bootstrap` : re-sync 6 h (borne d'audit respectée).
- Guards/caches (`billing.guard` 10 min, `cache.service` 5 min, interceptor 60 s
  unref) : nettoyage de Maps en mémoire, aucune requête.
- Web (Vercel) : crons limités à `/api/billing/cron-trigger` 1×/jour ; pas de
  fonction planifiée Netlify ; pas de workflow GitHub Action `schedule:`.
- Mobiles (Flutter/Capacitor) : aucun plugin background (workmanager/
  background_fetch/FCM) — les timers (poll chat 4-5 s, présence 30 s) ne tournent
  que pendant une session ouverte : activité utilisateur légitime.
- Desktop (Tauri) : boucle de sync seulement pendant l'exécution de l'app.

### 7.3 Correctifs (commit de ce jour)

| # | Fichier | Avant | Après |
|---|---|---|---|
| 1 | `whatsapp-worker.service.ts` | `setInterval(2 s)` permanent | boucle événementielle adaptative : signal à l'enfilage (`WhatsAppQueueSignalService`, drain immédiat, latence inchangée) → fenêtre active 2 s bornée 2 min → nuit = tick programmé À L'OUVERTURE de la fenêtre 07-20 h → file vide = balayage 6 h → backlog bloqué = 15 min. Ordre des contrôles : fenêtre AVANT espacement/gouverneur |
| 2 | `subscription-lifecycle.service.ts` | `@Cron(EVERY_HOUR)` | `@Cron('0 */6 * * *')` (4×/jour, aligné balayages ; rattrapage paresseux `catchUpTenant()` garantit le statut à jour à chaque lecture) |
| 3 | `docker-compose.prod.yml` | healthcheck `/api/ready` 10 s | healthcheck `/health` (liveness pure) 30 s |

Trafic de fond attendu après déploiement : crons métier (~12/j) + balayages 6 h
(4×/j × 4 dispatchers + helm-connect) + cron Vercel 1×/j ≈ **20-25 réveils
courts/jour** → compute éveillé ~1-2 h/jour → retour au projection **$5-10/mois**.

### 7.4 Procédure de vérification après déploiement Railway

1. `python3 scripts/neon-probe-top-queries.py 5` — sond générique (top deltas
   pg_stat_statements sur 5 min) : attendu AUCUNE requête récurrente < 15 min.
2. Console Neon > compute AcademiaHelm > Suspend after inactivity = **5 min**.
3. Railway > Deployments : vérifier que le commit de ce jour est bien déployé
   (l'auto-déploy avait déjà échoué silencieusement une fois, cf. §5).
4. Si la base ne dort toujours pas ALORS QUE le sond est propre : le pingeur
   externe « Process A » (cf. §5-§6, jamais identifié) vit hors dépôt —
   éradication par rotation du mot de passe `neondb_owner` (§6.4.2).

### 7.5 Vérification LIVE (20/12/2026, déploiement 4a59595 à 07:58 UTC)

- **Avant déploiement** (sond 07:56-08:01, `neon-probe-top-queries.py 5`) :
  `SELECT "public"."whatsapp_logs"…` ≈ **1 195 appels/min** (polling 2 s du
  worker, plusieurs centaines d'appels cumulés pendant la fenêtre d'envoi) —
  le réveil permanent était bien le coupable n°1.
- Déploiement Railway vérifié : `/health` → `{"version":"1.0.136",
  "commit":"4a59595"}` (auto-déploy GitHub opérationnel).
- **Après déploiement** (sond 08:08-08:11, `neon-probe-app-only.py 3`) :
  **AUCUNE requête applicative** — zéro tick worker, zéro poller. Seuls les
  moniteurs internes Neon (neon.*, pg_*) apparaissent ; ils tournent DANS le
  compute et ne réarment pas l'autosuspend.
- Verdict : *sans utilisateur, la base doit afficher « Suspended » ≤ 5 min*
  après la dernière requête (à confirmer dans la console Neon).
- Reste humain (cf. §6.4) : rotation du mot de passe `neondb_owner` pour tuer
  définitivement le « Process A » historique s'il survit hors dépôt, et
  vérification de la liste complète des services Railway (aucun worker oublié).

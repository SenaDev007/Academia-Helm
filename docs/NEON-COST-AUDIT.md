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

## 8. Passe STRICTE du 20/12/2026 (v2) — Railway ET Neon, zéro tâche programmée

> Demande promoteur (même jour) : « ce travail n'est pas seulement sur Néon,
> il est aussi valable pour Railway » et, pour WhatsApp : « tant que
> l'utilisateur n'utilise pas WhatsApp, le WhatsApp ne doit pas fonctionner
> pour éveiller la base de données Néon et Railway pour rien — il faut être
> vraiment strict ». Le §7 laissait ~20-25 réveils courts/jour (crons métier,
> balayages 6 h, cron Vercel). Cette passe les élimine TOUS : **zéro tâche
> programmée** ne subsiste dans l'API.

### 8.1 Ce qui change (commit 1.0.138)

| # | Élément | Avant (§7) | Après (§8 STRICT) |
|---|---|---|---|
| 1 | Worker WhatsApp — file VIDE | balayage de rattrapage 6 h (4 réveils Neon/jour SANS usage) | **ARRÊT COMPLET** — plus aucun timer ; réarmement uniquement par enfilage (signal) ou boot |
| 2 | Worker WhatsApp — backlog bloqué (limite Meta) | 15 min indéfiniment (96 réveils/jour possibles) | 4 essais de 15 min (~1 h) puis **arrêt** — réarmé par enfilage/boot |
| 3 | Worker WhatsApp — nuit (fenêtre 07-20 h) | tick à l'ouverture de la fenêtre | CONSERVÉ uniquement s'il y a des messages réellement en attente (usage réel, pas « pour rien ») ; le conteneur endormi tue le timer de toute façon → rattrapage au boot suivant |
| 4 | 16 `@Cron` métier (compta 8 h, recovery 2 h, closure 23 h 59, auto-recovery 3×/j, RH 7 h, billing 9 h + 4×/j, SaisieMaster 4×/j, drafts 2 h, Federis minuit, rollovers 2 h/2 h 05, lifecycle 4×/j, 4 dispatchers 4×/j) | réveils programmés tant que le conteneur survit | **SUPPRIMÉS** — remplacés par `common/boot-catchup.ts` : un unique run 10-65 s après le BOOT (boot = réveil par un utilisateur ou un déploiement → activité 100 % « causée utilisateur ») |
| 5 | `@Interval(6 h)` helm-connect (re-purge) | 4 réveils/jour | SUPPRIMÉ — purge au boot + à l'onboarding uniquement (idempotente) |
| 6 | `ScheduleModule.forRoot()` | enregistré | **RETIRÉ** de `app.module.ts` — un futur `@Cron` planterait au boot (garde-fou anti-réintroduction) |
| 7 | Anti-doublons | n/a (crons une fois/jour) | natifs conservés (comptaAutoExportLastSent, billingReminderLog, flags follow-up, niveaux de relance, transitions idempotentes) + gardes in-process « 1 run/jour » (recruitment-summary, billing-reminders, auto-recovery par tenant) |

### 8.2 Sémantique fonctionnelle — ce que perd/change l'utilisateur

- **Un job quotidien s'exécute au PREMIER réveil du jour** (première connexion
  d'un utilisateur) au lieu de son heure historique. Sous mode sommeil, un
  cron nocturne ne s'exécutait de toute façon JAMAIS (conteneur tué) : le
  rattrapage boot est donc strictement supérieur (il s'exécute, au réveil).
- **WhatsApp** : envoi immédiat à l'enfilage (inchangé) ; un message non
  urgent enfilé la nuit part à la première activité du matin (boot ou
  enfilage) au lieu d'un tick automatique 07:00 — le conteneur endormi
  rendait ce tick de toute façon inopérant.
- **Facturation** : statut d'abonnement toujours exact grâce au rattrapage
  paresseux `catchUpTenant()` à chaque lecture (inchangé).

### 8.3 Ce qui reste DANS le process mais ne réveille RIEN (vérifié)

- Moniteur mémoire 10 min (main.ts), caches 5/10 min (cache.service,
  billing.guard), sweep connexions 60 s unref (interceptor) : **zéro SQL,
  zéro réseau** — Maps en mémoire uniquement.
- Rattrapages boot one-shot (worker WhatsApp 20 s, dispatchers 30 s,
  jobs métier 10-65 s, purge Helm Connect 90 s) : s'exécutent UNE fois par
  boot, jamais périodiquement.
- Chat/emails/posts programmés : armés en mémoire (setTimeout unref) par
  item, à leur date exacte ; aucun polling.

### 8.4 Pingeurs EXTERNES (hors code — checklist exploitant Railway)

Un ping HTTP entrant réveille Railway ET réarme sa veille ; c'est le seul
mécanisme capable de maintenir le backend éveillé désormais :
1. **Railway** : aucun cron intégré ne ping l'API ; vérifier qu'aucun
   « Healthcheck Path » permanent n'est configuré sur le service API
   (le healthcheck Railway ne court que pendant les déplois).
2. **Vercel** : aucune clé `crons` dans vercel.json (vérifié) ; vérifier
   aussi le tableau de bord Vercel → Cron Jobs (un `/api/billing/cron-trigger`
   quotidien y figurait historiquement — à supprimer si présent).
3. **VPS OVH** (`docker-compose.prod.yml`) : le healthcheck interne
   (`curl /health` 30 s) ne ping que le conteneur local — mais si ce stack
   VPS tourne encore avec l'URL Neon de PROD, il éveille Neon au boot et via
   ses propres crons : le désactiver ou le pointe vers une base de test.
4. **« Process A »** (§5-§6, jamais identifié, vit hors dépôt) : rotation du
   mot de passe `neondb_owner` recommandée pour l'éradiquer définitivement.
5. **Moniteurs uptime externes** (UptimeRobot, BetterStack…) : s'ils pingent
   l'URL Railway, les désactiver — un ping toutes les X min = zéro sommeil.

### 8.5 Trafic de fond attendu après cette passe

**ZÉRO réveil programmé.** Neon ne peut être réveillé que par : (a) une
requête utilisateur réelle (web/mobile), (b) un boot de conteneur causé par
cette requête ou un déploiement, (c) un pingeur externe listé en §8.4.
Sans utilisateur connecté : Railway dort (scale-to-zero) et Neon affiche
« Suspended » ≤ 5 min après la dernière requête.

---

## 9. Audit du 25/12/2026 — « site en pause, pourtant Railway et Neon ne dorment pas »

> Contexte utilisateur : site mis en pause depuis quelques heures (vérifié :
> HTTP 402 `DEPLOYMENT_DISABLED` sur `academiahelm.com` ET `app.academiahelm.com`
> → le frontend ne peut pas être le réveil), personne actif, Railway et Neon
> « toujours éveillés ».

### 9.1 État vérifié en direct

- **Déploiement Railway = 1.0.175 / c3125f1** (passe STRICTE §8 incluse).
  Vérification repo : les seuls timers restants sont in-memory (moniteur
  mémoire, caches, sweep connexions) — **aucune tâche programmée** ne subsiste.
- **Mesures d'uptime `/health` (18:41-18:54 UTC)** :

  | Heure UTC | uptime | Boot | Interprétation |
  |---|---|---|---|
  | 18:41:37 | **10 s** | 18:41:27 | le conteneur **venait de dormir** — réveil par le 1ᵉʳ sond diagnostic → le sommeil Railway fonctionne par intermittence |
  | 18:44:32 | 185 s | 18:41:27 | même boot |
  | 18:54:04 | **757 s** | 18:41:27 | **après 9,5 min de silence total (zéro requête de notre part), il ne s'était PAS rendormi** (seuil Railway 5-10 min) → activité externe pendant la fenêtre |
  | 19:07:12 | **1545 s** | 18:41:27 | après une 2ᵉ fenêtre de **12 min** de silence total : toujours le même boot → **26 min d'affilée éveillé sans trafic** → un acteur externe (pingeur) ou un trafic sortant le maintient éveillé après chaque boot |

- **`/api/ready` toujours actif** (vérifié live 18:55:30 UTC, `database:
  connected`) : chaque appel exécute `SELECT 1` → **tout monitor pointé dessus
  réveille Railway ET Neon à chaque ping**. C'est le réveil « à deux étages »
  parfait : Railway maintenu éveillé par la requête, Neon par le SQL.

### 9.2 Explication fondamentale (à retenir)

La « pause » du site (Vercel) n'arrête **ni Railway ni Neon** — trois
plateformes indépendantes. Railway ne dort que si le mode Serverless/app
sleeping est activé **ET** qu'aucun trafic (entrants comme sortants — docs
Railway : détection sur le trafic SORTANT) pendant ~5-10 min. Neon ne dort
qu'après 5 min **sans aucune requête SQL**. Hors utilisateurs réels, les
seuls réveilleurs possibles : §8.4 (monitors externes, Process A, autosuspend
désactivé, VPS, 2ᵉ service) + desktop app laissée ouverte (boucle de sync).

### 9.3 Instrumentation ajoutée (commit du jour) — traquer le pingeur en flagrant délit

`common/middleware/ping-trace.middleware.ts` + branchement `main.ts` :
loggue chaque GET/HEAD sur les routes de diagnostic publiques (`/`, `/health`,
`/api/health`, `/api/health/db`, `/api/ready`, `/ping…`) avec **IP réelle**
(`cf-connecting-ip`), **User-Agent** et flag **« SQL (réveil Neon) »** pour
`/api/ready` et `/api/health/db`. Pass-through pur, zéro SQL ajouté.

**Exploitation** : Railway > service api > Deployments > Logs, filtre
`[PingTrace]` → cadence + chemin + IP + UA identifient le pingeur sans
ambiguïté. À retirer une fois le coupable éradiqué (optionnel).

### 9.4 Plan de vérification (ordre strict, côté exploitant)

1. **Railway > Deployments > Logs** : filtrer `[PingTrace]`. Les sondes de
   diagnostic du 25/12 apparaissent à 18:41, 18:44, 18:54, 18:55:30 UTC + le
   boot du déploiement de ce commit — ne pas les confondre avec le pingeur.
2. **Neon** : compute → « Last active » + **Suspend after inactivity = 5 min**
   (jamais « Always active »).
3. **Sond SQL** : `NEON_PWD=… python3 scripts/neon-probe-top-queries.py 5` —
   si `findPendingDue` progresse 1×/min → **Process A vivant** → rotation du
   mot de passe `neondb_owner` (recommandée depuis §5.5/§6.4, jamais faite ;
   de toute façon obligatoire — credentials circulés en clair) puis
   DATABASE_URL à jour dans Railway + Vercel + redéploiement. La rotation tue
   Process A où qu'il vive (auth 28P01 à son tick suivant).
4. **Monitors externes** (UptimeRobot, BetterStack, cron-job.org, status
   pages…) pointant `api.academiahelm.com` : supprimer les checks. **JAMAIS**
   pointer `/api/ready` (SELECT 1 par appel) ; même `/health` (zéro SQL)
   maintient Railway éveillé → en mode sommeil, tout monitor doit disparaître.
5. **Railway > projet** : liste de TOUS les services (2ᵉ API/worker oublié) ;
   vérifier Serverless/app sleeping activé sur le service API ; vérifier
   l'absence de Static Outbound IP (caveat docs Railway : maintient éveillé).
6. **VPS OVH** : `docker ps` — le stack `docker-compose.prod.yml` ne doit pas
   tourner avec l'URL Neon de prod.
7. **Desktop app** laissée ouverte dans une école (boucle de sync pendant
   l'exécution de l'app) : vérifier les sessions/utilisateurs connectés.

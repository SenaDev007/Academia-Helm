# Checklist — Politesse des messages parents & re-registration WhatsApp

> Retour promoteur 2026-12-09 : tous les messages envoyés aux **parents** doivent
> commencer par « Bonjour Monsieur/Madame, ». Ce document fait le point sur ce qui
> est **déjà actif en production** et ce qui exige une **re-registration chez Meta**.

## 1. État par canal — ce qui est déjà actif ✅

| Canal / chemin | Templates | Formule | Statut |
| --- | --- | --- | --- |
| **Gupshup** (`whatsapp.service.ts`) | `recu_paiement`, `bulletin_periodique` | `renderBody()` rend le texte **local** du registre → politesse appliquée à l'envoi | ✅ **Actif immédiatement** |
| **Liens wa.me** (tous modules web+mobile) | — (texte libre) | « Bonjour Monsieur/Madame, » déjà en place | ✅ Actif |
| **Helm Connect** (`helm-connect-finance-notification.service.ts`) | reçu de paiement | message libre « Bonjour Monsieur/Madame, » | ✅ Actif |
| **Federis** — examens nationaux (`federis-school-exams.service.ts`) | — (email + chat) | « Bonjour Monsieur/Madame, » | ✅ Actif |
| **Identifiants compte parent** (`parent-account-notification.service.ts`, template email) | — (email/SMS/WhatsApp) | « Bonjour Monsieur/Madame, » | ✅ Actif |
| **Seed communication** (rappels/validations) | — (email) | « Bonjour Monsieur/Madame, » | ✅ Actif (seed à rejouer pour les écoles existantes, voir §4) |
| **SMS reçu finance** (`receipt-notification.service.ts`) | — | en-tête corrigé « ACADEMIA HELM » | ✅ Actif |
| **WhatsApp Cloud** (`whatsapp-cloud.service.ts`) | 6 modèles (§2) | envoi `type: 'template'` → le texte vient du modèle **approuvé chez Meta** | ⚠️ **Re-registration requise** |

## 2. Les 6 templates Cloud à re-registrer chez Meta

Le catalogue local `apps/api-server/src/communication/services/whatsapp-cloud-templates.ts`
est déjà à jour (« Bonjour Monsieur/Madame, {{…}} »), **variables et compteurs
conservés** — seuls les mots statiques changent :

| metaName | Corps (nouveau) |
| --- | --- |
| `recu_paiement_scolarite` | (voir catalogue ligne ~113) |
| `rappel_echeance_scolarite` | (voir catalogue ligne ~139) |
| `absence_eleve` | (voir catalogue ligne ~164) |
| `bulletin_disponible` | « Bonjour Monsieur/Madame, {{1}} vous informe que le bulletin de la période {{2}} de {{3}} est disponible. Téléchargez-le ici : {{4}}. Contact de l'école : {{5}}. Merci. » |
| `note_publiee` | (voir catalogue ligne ~226) |
| `annonce_ecole` | (voir catalogue ligne ~251) |

### 3. Procédure de re-registration (une commande)

```bash
# 1. Prérequis : token système + WABA (les mêmes variables que l'API) et typescript
cd apps/api-server && npm i typescript --no-save
source .env   # WHATSAPP_ACCESS_TOKEN, WHATSAPP_WABA_ID

# 2. Voir le catalogue local + l'état Meta (statuts APPROVED/PENDING)
node scripts/register-whatsapp-cloud-templates.mjs --list

# 3. Soumettre tous les payloads mis à jour
node scripts/register-whatsapp-cloud-templates.mjs --submit

# 4. Vérifier l'approbation (review Meta ≤ 24 h)
node scripts/register-whatsapp-cloud-templates.mjs --list
```

⚠️ **Règle Meta** : un modèle APPROUVÉ ne peut pas être réédité en resoumettant
le même nom (erreur `132000 — Template name already exists`). Deux options :

- **Option A (recommandée, zéro downtime)** : soumettre un nouveau nom
  `bulletin_disponible_v2` (renommer `metaName` dans le catalogue avant `--submit`),
  attendre l'APPROVED, puis basculer le catalogue sur `_v2` et supprimer l'ancien :
  `node scripts/register-whatsapp-cloud-templates.mjs --delete bulletin_disponible`.
- **Option B** : `--delete` immédiat puis `--submit` du même nom — les envois
  tombent en échec (et repli email/piste) pendant la review. À éviter en période
  de publication de bulletins.

**Important : la compatibilité des envois est déjà garantie côté code** — les
composants envoyés (`buildCloudSendComponents`) ne transportent que les
variables ; le nombre de placeholders `{{1}}…{{n}}` n'a pas changé.

### 4. Points de vigilance

1. **Seed communication** : les corps corrigés ne s'appliquent aux écoles déjà
   provisionnées qu'en rejouant le seed (ou en réécrivant les templates stockés
   en base) — à planifier avec l'équipe back-office.
2. **Snapshots Gupshup** (`scripts/gupshup-templates.json`) : uniquement des
   templates staff (tests, documents pédagogiques) — le vouvoiement par nom y
   est acceptable, aucune action.
3. **Re-review Meta** : category UTILITY inchangée → peu de risque de rejet ; les
   exemples (`example`) restent réalistes et conformes aux règles Meta.
4. **Vérification post-approbation** : envoyer un bulletin test à un parent
   pilote et contrôler la première ligne du message reçu.

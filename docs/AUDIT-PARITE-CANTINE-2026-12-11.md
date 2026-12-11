# AUDIT DE PARITÉ 100 % — MODULE CANTINE (web ↔ mobile)

**Date** : 2026-12-11 · **Web** : `ShopCanteenModulePage mode='canteen'` (version ROUTÉE `/app/canteen` — référence) ·
**Mobile** : 3 fichiers Dart (4 720 lignes) · **Version mobile** : 1.0.34+41

## 1. Référence retenue

Le web a DEUX pages hôtes : `CanteenModulePage.tsx` (orpheline — aucun import dans `app/`) et
`ShopCanteenModulePage.tsx` mode canteen (SEULE ROUTÉE sur `/app/canteen`). La parité mobile cible la
**version routée** : 12 sous-modules. Les sous-modules « Caisse / Vente journalière / Bilan annuel »
(codés mais **absents du menu routé web** — surface API `/canteen/business/*` complète) ne sont PAS
répliqués pour rester en parité exacte avec ce que l'utilisateur voit sur le web.

## 2. Tableau de conformité onglet par onglet

| # | Onglet | Web | Mobile (avant) | Mobile (après) | Endpoints | Statut |
|---|---|---|---|---|---|---|
| 1 | **Tableau de Bord** | 4 KPIs + Menu du Jour + Service temps réel + Alertes | ✅ mais formes de données FAUSSES (activités/alertes vides) | ✅ parsing aligné backend `{label,time}` + incidents `{incidentType,description,severity}` | GET `/canteen/dashboard` | **100 %** |
| 2 | **Menus** | CRUD complet (Planifier/Modifier/Supprimer), 3 types repas, BENIN_DISHES (10+20+8 plats), vue Liste/Calendrier, statuts Publié/Brouillon/Modifié | ❌ lecture seule | ✅ CRUD complet + BENIN_DISHES copie EXACTE + bascule Liste/Calendrier (calendrier = placeholder actif web) | GET/POST/PUT/DELETE `/canteen/menus(/:id)` | **100 %** |
| 3 | **Inscriptions** | 3 cartes résumé, wizard 3 étapes (Classe→Élève→Régime), Valider/Rejeter | ❌ **ONGLET MORT** (retombait sur le Dashboard) | ✅ cartes + wizard 3 étapes (GET /classes, GET /students?classId=) + Valider/Rejeter | GET/POST `/canteen/enrollments`, PUT `/:id/validate` | **100 %** |
| 4 | **Élèves inscrits** | Effectif, présence mensuelle, Exporter (décoratif) | ✅ liste basique | ✅ + recherche locale + barre présence + Exporter inerte (parité) | GET `/canteen/enrollments` | **100 %** |
| 5 | **Présences** | Pointage en Direct, toggle Présent/Absent, Synthèse (Prévus/Servis/En Attente/Taux) | ❌ **CASSÉ** — `date` requis omis → liste vide | ✅ FIX `date` ISO + toggle (POST meal-services avec **studentId**) + synthèse complète | GET `/canteen/attendance?date=`, POST `/canteen/meal-services` | **100 %** |
| 6 | **Régimes & Allergies** | 4 cartes risque, profils (badges sévérité, PAI, Aliments Interdits), consignes | ❌ liste générique | ✅ 4 cartes + profils complets + consignes d'urgence | GET `/canteen/diets` | **100 %** |
| 7 | **Paiements** | 4 KPIs, « Enregistrer un Paiement », statuts Payé/En attente/Partiel/Retard | ❌ lecture seule | ✅ KPIs (précédence `??` corrigée comme le fix web) + modale paiement (sélection élève + 4 modes) | GET/POST `/canteen/payments` | **100 %** |
| 8 | **Stocks** | 4 KPIs, Entrée/Sortie, statuts OK/Faible/Critique | ❌ lecture seule | ✅ KPIs + modales Entrée/Sortie (sélection article + quantité) | GET/POST `/canteen/stocks` | **100 %** |
| 9 | **Fournisseurs** | cards + note étoiles + Nouveau + Dernières Commandes (vide) | ❌ lecture seule | ✅ cards + étoiles + modale création + commandes vides (parité) | GET/POST `/canteen/suppliers` | **100 %** |
| 10 | **Incidents & Hygiène** | 4 KPIs + journal + « Signaler un Incident » (Type/Sévérité/Description) | ❌ lecture seule | ✅ KPIs + journal + modale signalement | GET/POST `/canteen/incidents` | **100 %** |
| 11 | **Rapports** | 3 templates « Générer » → **toast « sera généré prochainement » (stub web)**, Analyse Performance, Sarah AI (décoratif) | ⚠️ 3 KPIs | ✅ PARITÉ EXACTE du stub : mêmes 3 templates + même toast + analyse KPIs + Sarah AI | GET `/canteen/dashboard` | **100 %** |
| 12 | **Paramètres** | Horaires (4), Abonnements (2 switches), Notifications (3), Enregistrer (PUT), Archivage (décoratif) | ❌ lecture clé/valeur | ✅ 4 horaires (time picker), 5 switches, PUT Enregistrer, archivage inerte (parité) | GET/PUT `/canteen/settings` | **100 %** |

## 3. Exports / Imports Excel & PDF

**Aucun des deux côtés.** Vérifié web : aucune librairie xlsx/jsPDF/csv, aucun handler — les boutons
« Exporter », icônes Download, « Télécharger le Guide QHSE » et les 3 templates de rapports sont
**décoratifs ou stubs** (« sera généré prochainement »). Parité exacte : le mobile reproduit ces
éléments INERTES (avec commentaires ⚠️ dans le code) — aucune divergence de comportement.

## 4. Corrections majeures apportées au mobile

1. **BUG bloquant** — onglet « Inscriptions » mort (id absent du switch) → wizard complet.
2. **BUG bloquant** — Présences vide (`date` requis par l'API manquant → `new Date(undefined)`).
3. **BUG** — Dashboard : formes `recentActivity`/`alerts` supposées (`{student,time,status}`) ≠ backend réel (`{label,time}` + incidents bruts) → tuiles vides. Aligné sur la forme réelle.
4. **BUG** — pointage envoyait l'id d'inscription au lieu de `studentId`.
5. Module passé de **lecture seule → CRUD complet** (menus, inscriptions, paiements, stocks, fournisseurs, incidents, paramètres).
6. Élimination de tout composant générique `ComplResourceLoader` (remplacé par onglets dédiés à parité).

## 5. Résumé

- **12/12 sous-modules** à parité, **7 CRUD complets**, 0 endpoint divergent (signatures vérifiées
  dans `modules-complementaires.controller.ts` §9.1 et `canteen.service.ts`).
- Zéro nouvelle dépendance Flutter.
- Note : le sous-ensemble métier `/canteen/business/*` (Caisse/Vente/Bilan) existe côté API et web
  (code orphelin non routé) — hors périmètre de parité tant qu'il n'est pas visible dans le menu web.

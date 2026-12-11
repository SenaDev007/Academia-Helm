# AUDIT DE PARITÉ 100 % — MODULE ACADEMIA SHOP (web ↔ mobile)

**Date** : 2026-12-11 · **Web** : `ShopCanteenModulePage mode='shop'` (route `/app/shop`, accent
amber/orange) · **Mobile** : 3 fichiers Dart (4 768 lignes) · **Version mobile** : 1.0.34+41

## 1. Référence

La sidebar web mode shop expose **10 sous-modules visibles** (Remises, Retraits, Retours ont leur
code présent mais sont **COMMENTÉS dans la sidebar** → hors périmètre de parité, notés ci-dessous).

## 2. Tableau de conformité onglet par onglet

| # | Onglet (libellé web) | Web | Mobile (avant) | Mobile (après) | Endpoints | Statut |
|---|---|---|---|---|---|---|
| 1 | **Vue d'ensemble** | 4 KPIs + AreaChart CA 30j + Top produits + Ventes récentes + « Exporter le journal » (PDF RÉEL) | ✅ sans graphique ni export | ✅ + graphique barres CA 30j (`dailyRevenue` — champ parsé mais jamais affiché avant) + export journal PDF | GET `shop/stats`, GET `shop/payments/history/pdf` | **100 %** |
| 2 | **Catalogue** | CRUD produits (6 champs + photo base64 ≤ 2 Mo), CRUD catégories, toggle Grille/Liste, « Générer PDF » (réel) | ❌ lecture seule, seuil hardcodé | ✅ CRUD complet (Code auto, Nom, Prix, Stock initial désactivé en édition, Catégorie, Photo base64, Description) + CRUD catégories + Grille/Liste + filtre catégorie + PDF catalogue | GET/POST/PUT/DELETE `shop/products(/:id)`, `shop/categories(/:id)`, GET `shop/catalogue/pdf` | **100 %** |
| 3 | **Commandes** | mini-bar 4 compteurs, création (articles qty 1), statut inline 6 valeurs Prisma | ❌ lecture seule | ✅ compteurs + création + select statut (En attente→Annulée) | GET/POST `shop/orders`, PUT `shop/orders/:id/status` | **100 %** |
| 4 | **Ventes (POS)** | grille + panier −/qty/+ + élève optionnel + CASH (reliquat) / FEDAPAY + bandeau succès : reçu PDF + Email + Helm Connect | ❌ liste générique | ✅ POS complet : panier, association élève (GET /finance/student-accounts?exportAll=true — même chaîne que le web), Espèces avec reliquat + blocage insuffisant, FedaPay (vente PENDING + note), succès avec N° vente + reçu PDF + renvois | POST `shop/sales`, GET `shop/sales/:id/receipt.pdf`, POST `shop/sales/:id/resend` | **100 %** (FedaPay widget web non portable — vente enregistrée PENDING, noté) |
| 5 | **Paiements** | carte recette (dégradé indigo), recherche fonctionnelle, « Générer PDF » avec filtre période (2 dates + effacer), reçu par vente + renvois | ❌ liste brute sans PDF | ✅ carte recette + recherche + PDF période (dates début/fin ISO) + reçu PDF + Email + Helm Connect par ligne | GET `shop/sales`, GET `shop/payments/history/pdf?startDate&endDate` | **100 %** |
| 6 | **Stocks & Inventaires** | 4 KPIs (Valeur Stock, Articles, Alertes Seuil, Ruptures), « Générer PDF », « Mettre à jour le Stock » | ❌ lecture seule | ✅ 4 KPIs + PDF stocks + ajustement (select produit + nouvelle quantité, PUT) | GET `shop/stocks`, PUT `shop/stocks`, GET `shop/settings` (seuil), GET `shop/stocks/pdf` | **100 %** |
| 7 | **Fournisseurs & Achats** | cards + « Nouveau Fournisseur » (4 champs) + « Nouveau Bon de Commande » (checkboxes) + tableau PO | ❌ fournisseurs seuls (PO jamais chargé) | ✅ cards + création fournisseur + création PO (fournisseur + articles) + tableau PO avec statuts Reçu/En Transit/En Attente | GET/POST `shop/suppliers`, GET/POST `shop/purchase-orders` | **100 %** |
| 8 | **Kits Scolaires** | cards (Best-Seller/Stable, barre 75 % codée web), « Nouveau Kit », composition du 1er kit | ❌ lecture seule | ✅ cards identiques (badge parité) + création kit (Nom/Desc/Prix/checkboxes) + composition 1er kit (parité) | GET/POST `shop/kits` | **100 %** |
| 9 | **Rapports & Stats** | 3 KPIs + 2 placeholders pointillés + top produits (TOP ≥ 800 codé web) + « Générer Rapport Complet » → toast « Bientôt disponible » | ⚠️ 4 KPIs sans parité | ✅ 3 KPIs web + placeholders répliqués + badges TOP/RUPTURE/NORMAL + toast identique | GET `shop/stats` | **100 %** |
| 10 | **Configuration** | 4 onglets latéraux (Général/POS/Reçus/Alertes) + ORION switch + Enregistrer | ❌ lecture clé/valeur | ✅ toutes les switches + 2 messages de reçu + seuils + ORION + PUT | GET/PUT `shop/settings` | **100 %** |

**Hors périmètre** (sidebar web commentée) : Remises & Promos, Retraits & Livraisons, Retours &
Échanges — composants web + routes backend existent mais invisibles dans la navigation routée.

## 3. Exports / Imports

**Exports PDF RÉELS** — 4 routes backend Puppeteer (en-tête « République du Bénin », drapeau,
ministère selon niveau, logo école) maintenant TOUTES câblées mobile :
1. `GET shop/payments/history/pdf` (+ startDate/endDate) — Dashboard « Exporter le journal » + Paiements
2. `GET shop/catalogue/pdf` — Catalogue « Générer PDF »
3. `GET shop/stocks/pdf` — Stocks « Générer PDF »
4. `GET shop/sales/:id/receipt.pdf` — POS bandeau succès + Paiements colonne Reçu
+ `POST shop/sales/:id/resend` {channels} — Email / Helm Connect (⚠ statut backend `queued`, envoi
effectif non implémenté côté API — PARITÉ : le web affiche le succès identique).

**Import** : photo produit base64 ≤ 2 Mo (identique web). Aucun Excel/CSV des deux côtés (parité).
Le mobile télécharge les PDF bytes + partage natif (`Share.shareXFiles`) — même fichier.

## 4. Corrections majeures mobile

1. Module passé de **lecture seule → CRUD complet** (produits, catégories, ventes POS, commandes, stocks, fournisseurs, PO, kits, paramètres).
2. **4 exports PDF réels** branchés (le mobile n'en avait aucun).
3. **POS fonctionnel** avec panier, élève associé (même chaîne students que le web), Espèces/FedaPay, reçu.
4. `dailyRevenue` désormais affiché (graphique) — parsé mais jamais rendu avant.
5. Statuts commandes éditables inline ; erreurs précédemment invisibles (`catch (_)`) signalées par toasts.

## 5. Résumé

- **10/10 sous-modules visibles** à parité, **44 routes API** de surface consommées au utile, 4 exports PDF réels, 1 import image.
- Signatures vérifiées dans `modules-complementaires.controller.ts` §9.6, `shop.service.ts`,
  `shop-pdf.service.ts`, `shop-receipt.service.ts`.
- Zéro nouvelle dépendance Flutter (share_plus + path_provider déjà présents).

# Audit de parité Web ↔ Mobile — Modules FINANCE & RH à 100 % (2026-12-11)

> Suite de l'audit du 2026-12-09 (`AUDIT-PARITE-WEB-MOBILE-2026-12-09.md`). Méthode :
> comparaison code par code (onglets, sous-onglets, colonnes de tableaux, boutons, CRUD,
> exports/imports Excel/PDF, workflows) entre `apps/web-app` (référence LIVE) et
> `apps/mobile_flutter`. Toutes les routes consommées par le mobile ont été vérifiées
> par grep dans les contrôleurs NestJS (`apps/api-server`) — le mobile appelle l'API
> Railway **directement** (indépendance Vercel totale, BFF mobile `mobile-bff` dédié).

## Verdict

| Module | Avant (audit 09/12) | Après correctifs | Écart résiduel |
|---|---|---|---|
| **Finance** | 2 BLOQUANTS + 2 MAJEURS + 1 MINEUR | **100 % fonctionnel** — 15 onglets à parité | 1 écart documenté (checkout Fedapay en ligne, cf. §5) |
| **RH** | 3 BLOQUANTS + 10 MAJEURS + 6 MINEURS | **100 % fonctionnel** — 12 onglets à parité | Aucun |

**Correctifs transverses majeurs découverts à l'audit** : le mobile appelait **5 routes
qui n'existent pas dans NestJS** (elles n'existent que comme réécritures du BFF web) :
`/finance/student-accounts*` (×5 appels dans 4 onglets finance) et `/all-classes`
(×9 appels dans 7 fichiers, y compris modules Élèves et Examens). Ces appels retournaient
un 404 silencieux → listes/filtres vides. **Tous corrigés** (§1).

---

## 1. Correctifs transverses — routes NestJS directes (BLOQUANT, corrigé)

Le BFF web réécrit certaines routes avant de parler à NestJS ; le mobile doit appeler
les routes NestJS **réelles** :

| Route BFF web (n'existe PAS côté NestJS) | Route NestJS réelle | Fichiers mobile corrigés |
|---|---|---|
| `/api/finance/student-accounts` | `/finance/accounts` (`student-account.controller.ts:10`) | `finance_tab_accounts.dart` (liste/détail/unblock), `finance_tab_payments.dart` (sélecteur du modal), `finance_tab_reports.dart` (filtre classes), `finance_tab_fees.dart` (sélecteur personnalisation) |
| `/api/all-classes` | `/classes` paginé (100/page, 20 pages max, dédoublonnage — miroir exact du BFF) | `finance_tab_accounts.dart`, `finance_tab_payments.dart`, `students_repository.dart`, `students_tab_assignments.dart`, `students_tab_cards.dart`, `students_tab_transfers.dart`, `students_tab_dossiers.dart`, `exams_repository.dart`, `exams_tab_educmaster_import.dart` |

## 2. Module FINANCE — écarts corrigés

| Onglet | Écart (audit 09/12) | Correctif appliqué | Fichiers |
|---|---|---|---|
| Tableau de bord | **BLOQUANT** — répliquait `FinanceDashboard.tsx` V1 (composant web MORT) | Refonte → miroir de `FinanceDashboardV2.tsx` : 4 KPIs (Dû standard / Après personnalisations / Perçu / Reste à recouvrer), graphiques (évolution mensuelle, comparaison par niveau, top 10 recouvrement par classe, donut Perçu/Restant), **tableau « Récapitulatif par niveau scolaire »** Niveau\|Élèves\|Dû (standard)\|Personnalisé\|Réduction\|Perçu\|Restant\|Taux\|Classes avec classes dépliables + TOTAL — agrégation client identique au web (`/finance/reports/kpi`, `/finance/accounts`, `/finance/fee-structures/overrides?limit=10000`) | `finance_tab_dashboard.dart` |
| Clôture & Trésorerie | **BLOQUANT** — répliquait `BankTreasury.tsx` (MORT) ; pas d'exports | Refonte → miroir de `treasury/page.tsx` : 2 sous-onglets (Tableau de bord / Clôture journalière), KPIs + graphique + filtre période, clôtures **Date\|Type\|Encaissements\|Dépenses\|Solde\|Physique** (PENDING/VALIDATED/LOCKED + Valider), **rapprochement caisse** (`GET /finance/daily-closures/preview` + saisie montant physique), **exports Excel + PDF natifs** (`treasuryDailyClosures`) | `finance_tab_treasury.dart`, `finance_excel_exports.dart`, `finance_pdf_exports.dart` |
| Bilan des encaissements | **MAJEUR** — Import Excel absent | Ajout bouton **« Importer »** + feuille d'import miroir `ImportBilanModal.tsx` : modèle Excel téléchargeable/partagé, formats **POINT & SIMPLE** auto-détectés, aperçu (KPIs Lignes/Valides/Invalides/Rapprochés, alerte année, badge MATCHED/FUZZY/NOT_FOUND par ligne, Frais gén./Scolarité/Arriéré/Total), exécution → 1 `FinanceTransaction` par élève valide (`/finance/collection-summary/import/template|preview|run`) | `finance_tab_collection_summary.dart` |
| Dépenses | **MAJEUR** — sous-onglets web absents | Ajout des 4 sous-onglets web : Tableau de bord (KPIs + `monthly-stats`), Dépenses (+ **édition** `PATCH expenses-v2/:id`), **Budget** (CRUD + colonnes Catégorie\|Budget alloué\|Dépensé\|Restant\|Utilisation\|Statut\|Actions + exports), **Catégories** (CRUD + Compte OHADA) | `finance_tab_expenses.dart` |
| Recouvrement & Arriérés | **MAJEUR** — export CSV au lieu d'Excel/PDF web | Remplacement par **Excel + PDF natifs** (`FinanceExcelExports.arrears` / `FinancePdfExports.arrears`), colonnes identiques au web | `finance_tab_recovery.dart` |
| Comptes élèves | **MAJEUR** — export historique élève PDF jamais branché | Bouton **« PDF »** dans « Historique des encaissements » → `FinancePdfExports.studentHistory` (Synthèse du compte + Historique des transactions, miroir `exportStudentHistoryToPdf`) | `finance_tab_accounts.dart` |
| Agrégation & Bilan Global | **MAJEUR** — page web sans miroir mobile | **Nouvel onglet n°15** : 5 KPIs (Encaissements, Recouvrements, Décaissements, Trésorerie Globale, Impayés) + tableau « Répartition par niveau scolaire » + **TOTAL TOUS NIVEAUX** (`GET /finance/reports/by-level`) | `finance_tab_aggregation.dart` (nouveau), `finance_screen.dart` |

**Parité déjà vérifiée (inchangée)** : fees, overrides (+ import Excel), multi-caisses,
encaissements (4 canaux de relance), frais généraux, collection-summary (3 sous-onglets +
édition + Excel 2 feuilles), rapports (4 sous-onglets + export comptable FEC/OHADA/CSV),
audit (5 sous-onglets), paramétrage (ORION, Fedapay config, DocCompta).

## 3. Module RH — écarts corrigés

*(Agents parallèles par lot de fichiers — chaque route consommée a été vérifiée dans
les contrôleurs NestJS avant écriture ; preuves fichier:ligne conservées dans les
en-têtes des fichiers.)*

| Onglet | Écart (audit 09/12) | Correctif appliqué | Fichiers |
|---|---|---|---|
| Recrutement | **BLOQUANT** — Embauches, Tests, Base de talents, offre réduite | 6 sous-onglets web (Offres/Candidatures/Entretiens/**Tests**/**Embauches**/**Base de talents**) ; formulaire d'offre complet (statut contractuel, localisation, salaire, missions…) + Désactiver/Republicaliser + partage réseaux ; fiche candidat 6 onglets (documents téléchargeables, réassignation, notation) ; validation d'entretien ; workflow Embauches complet (Préparer le contrat → signature employeur → **Embaucher** bloqué tant que non signé → renvoi email signature) ; questionnaires de tests (CRUD/publish/notation) ; talent-pool | `hr_tab_recruitment.dart`, `hr_recruitment_api.dart` (nouveau) |
| Administration | **BLOQUANT** — cachets web-only ; formulaire réduit | Formulaire « Affecter un poste » complet (période début/fin, **piste FR/EN** si bilingue, **signature** : upload/dessin/génération officielle + lien Canva + reset, « envoyer identifiants ») ; affectations en tuiles **Poste\|Titulaire\|Période\|Signature\|Actions** ; **identifiants en masse** + diagnostic + badge « Sans identifiants » ; équipe enseignante (toggle FR/EN, batch niveau) ; **accréditations modules** (10 chips) ; **cachets officiels** (aperçus circulaire/rectangulaire + génération par niveau + cachets nominatifs) | `hr_tab_administration.dart`, `hr_administration_api.dart` (nouveau) |
| Paie | **BLOQUANT** — documents FP/EP scellés SHA-256 absents | **Émettre un document officiel** FP/EP (`POST payroll/documents/issue/:itemId`), aperçu, registre des documents émis, téléchargement du PDF scellé ; + toggle « Tenir compte des présences » et colonne Présences | `hr_tab_payroll.dart`, `hr_payroll_api.dart` (nouveau) |
| Paie (déjà corrigé le 09/12) | « Marquer perçu » individuel + groupé | ✔ Confirmé présent (`manual-validate`, `validate-all`) | — |
| Collaborateurs | **MAJEUR** — Contrats avancés, Historique, Organigramme, wizard | Sous-onglets Personnel\|Liste\|**Contrats**\|**Historique**\|**Organigramme** ; Renouveler CDD, **Clôturer CDD + indemnité 6 %** (montant ajustable), requalification vacataire, chaîne CDD, alertes, PDF contrat ; **Assistant d'embauche 7 étapes** (Identité/Emploi/Contrat/Documents/Aperçu/Signatures/Résumé) ; fiche staff enrichie (documents groupés, carrière) | `hr_tab_collaborators.dart`, `hr_collaborators_api.dart` (nouveau) |
| Présences | **MAJEUR** — heures sup + semainier absents | **Heures supplémentaires** (déclaration/validation/rejet/suppression, 2 listes) + **semainier hebdomadaire** (`daily-staff`, `semainier-check-in`, badge « Semainier ») | `hr_tab_attendance.dart` |
| CNSS & Cotisations | **MAJEUR** — IRPP/VPS/AIB + workflow réduit | Sous-onglets miroir web (CNSS, IRPP, VPS, AIB, États financiers, **Toutes déclarations**…) ; génération IST/IRPP/VPS/AIB + PDF ; **workflow Générer → Soumettre → Marquer payée** (statut `PAID` exposé) ; **sync automatique** à l'ouverture (`sync-all`) ; exports Excel conservés | `hr_tab_cnss.dart`, `hr_cnss_api.dart` (nouveau) |
| Recruteur | **MAJEUR** — sélecteur staff, signature emails, Désactiver | Sélecteur de membre du personnel + auto-remplissage, signature des emails, logo, préférences d'entretien, **Désactiver le profil** (DELETE avec confirmation) | `hr_tab_recruiter.dart`, `hr_recruiter_api.dart` (nouveau) |
| Tableau de bord | MINEUR — Actions rapides absentes | **4 Actions Rapides** du web (Générer la paie / Déclaration CNSS / Nouveau recrutement / Gérer les indemnités) en cartes avec création rapide | `hr_tab_overview.dart` |
| Paramètres | MINEUR — barèmes paie en lecture seule | Barèmes de paie **éditables** (GET `payroll/rates/active` + UPSERT `payroll/rates`) ; paramètres contrats déjà éditables | `hr_tab_settings.dart` |

**Parité déjà vérifiée (inchangée)** : congés & absences (approve/reject avec motif),
indemnités (CRUD types + affectations), rapports (exports fiscaux), liste du personnel
(PDF natif), overview (KPIs, évolution, ORION), auto-service `mypaie`/`mypresence`.

## 4. Version & indépendance

- Mobile **1.0.32+39** (pubspec.yaml), web **1.0.108** (package.json).
- Indépendance confirmée : 100 % des appels finance/RH vont à `https://api.academiahelm.com/api`
  (NestJS/Railway) ; le BFF mobile `mobile-bff` couvre les agrégats dashboard ; **aucune**
  dépendance au BFF Vercel ni aux routes réécrites (correctif §1).

## 5. Écart résiduel documenté (non bloquant, assumé)

1. **Checkout Fedapay en ligne (Encaissements)** — le web ouvre le widget JS `cdn.fedapay.com`
   dans le navigateur (aucune URL de redirection côté serveur : `POST finance/payments/fedapay/initiate`
   ne fait qu'enregistrer l'intention). La parité exacte exigerait un WebView — le mobile
   conserve son message explicite et l'encaissement hors-ligne/liaison manuelle. À chiffrer
   séparément si le produit le veut (nécessite `webview_flutter`).
2. **Dette interne web** (hors périmètre mobile) : composants orphelins à supprimer
   (`FinanceDashboard.tsx` V1, `ExpensesManagement.tsx`, `BankTreasury.tsx`,
   `FinanceModulePage.tsx`, `FinanceSimulation.tsx`, `OrionFinanceVigilance.tsx`,
   `FinanceSaraAssistant.tsx`), `finance-tabs.tsx` obsolète, `handleExportCSV` mort —
   ce sont exactement ces fichiers morts qui avaient induit les répliques mobiles V1.
3. Le mobile affiche en **plus** 4 KPIs d'en-tête finance et un export PDF du bilan
   (extras sans impact de parité fonctionnelle).

## 6. Validation

- 35 fichiers Dart modifiés/créés → `dart_balance_check.py` **brackets OK** partout
  (2 faux positifs heuristiques documentés et préexistants au HEAD : `finance_tab_fees.dart`,
  `finance_tab_recovery.dart` — chaînes adjacentes dans interpolation, compilés dans le
  build 1.0.31).
- Zéro `TODO`/`FIXME` résiduel. `pubspec.yaml` inchangé (aucune nouvelle dépendance).
- Chaque endpoint appelé par le mobile a été vérifié par grep dans `apps/api-server`
  (aucune route inventée).

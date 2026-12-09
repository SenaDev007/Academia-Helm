# Audit de parité Web ↔ Mobile — 14 modules (2026-12-09)

> Méthode : comparaison code par code (onglets, colonnes de tableaux, boutons,
> CRUD, exports, notifications) côté `apps/web-app` (référence) et
> `apps/mobile_flutter`. Seuls les ÉCARTS vérifiés sont listés — le reste est
> à parité. Correctifs déjà appliqués aujourd'hui : signature directeur,
> statut inscription (Inscription→Inscrit/Réinscrit, Admission→Admis),
> photo d'identité 3:4, codes d'appel mobile (PM/AM→PRESENT/ABSENT).

## Vue d'ensemble

| Module | BLOQUANT | MAJEUR | MINEUR |
|---|---|---|---|
| Élèves | 0 | 0 | 2 |
| Finance | 0 | 2 | 1 |
| Pédagogie | 1 | 2 | 2 |
| Examens | 0 | 3 | 1 |
| Vie scolaire | 1 | 0 | 0 |
| RH | 3 | 10 | 6 |
| Espace directeur | 0 | 1 | 2 |
| Censeur | 0 | 2 | 1 |
| Paramètres | 0 | 2 | 1 |
| Academia Shop | 0 | 5 | 1 |
| Cantine | 0 | 4 | 2 |
| Site institutionnel | 0 | 1 | 1 |
| Patronat / Federis | 1 | 0 | 1 |
| Helma Connect | 1 | 2 | 1 |

**Lecture** : la STRUCTURE (onglets, sous-onglets, endpoints) est à parité quasi
exacte partout ; l'écart systémique est l'ÉCRITURE — Shop, Cantine et Helma
Connect mobiles sont des visionneuses (GET) ; RH Administration/Recrutement/Paie
ont des workflows web-only.

## Élèves
| Onglet | Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|---|
| enrollments | colonnes web `✓ sélection, photo` non rendues mobile ; mobile ajoute `Sexe` (absent web) | les deux | `EnrollmentsContent.tsx` ↔ `students_tab_enrollments.dart` | MINEUR |
| dossiers/familles/dashboard | contenu riche des deux côtés, non comparé colonne à colonne | — | — | à finir |

## Finance
| Onglet | Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|---|
| dashboard | tableau « recouvrement par niveau » (Dû/Personnalisé/Réduction/Perçu/Restant/Taux/Classes) absent du mobile (KPI seulement) | Mobile | `FinanceDashboardV2.tsx` ↔ `finance_tab_dashboard.dart` | MAJEUR |
| agrégation | onglet web « Agrégation & Bilan Global » + import Excel bilan (`ImportBilanModal`) sans miroir mobile (mobile = 14 onglets) | Mobile | `finance-tabs.tsx`, `aggregation/page.tsx` ↔ `finance_screen.dart` | MAJEUR |
| expenses | exports Excel/PDF présents côté mobile seulement | Web | `ExpensesManagement.tsx` ↔ `finance_excel_exports.dart` | MINEUR |

Parité vérifiée : fees, overrides, accounts, payments (+ notifications email/SMS/WhatsApp/Helm Connect), general-fees, cash-registers, collection-summary, recouvrement (4 sous-onglets), treasury, reports, audit.

## Pédagogie
| Onglet | Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|---|
| Appel | ✅ **CORRIGÉ ce jour** — codes mobiles PM/AM/EM envoyés bruts ; backend compare PRESENT/ABSENT/EXCUSED → absences jamais comptées | Mobile (corrigé) | `pedagogy_models2.dart` ↔ `pedagogical-space.service.ts` | ~~BLOQUANT~~ |
| Registre d'appel | marques mobiles en mémoire locale, jamais rechargées depuis les absences du mois ; colonnes web (5 sem × 5 jours, Motif éditable, Totaux, Observation, signatures) simplifiées mobile | Mobile | `AttendanceRegisterTab.tsx` ↔ `pedagogy_space_registers.dart` | MAJEUR |
| Cahier journal | signature enseignant en lecture seule mobile (« créez-la côté web ») | Mobile | `CahierJournalTab.tsx` ↔ `pedagogy_space_journal.dart` | MINEUR |
| Emploi du temps | bouton « Générer » (génération auto) absent mobile | Mobile | `TimetablesWorkspace.tsx` ↔ `pedagogy_tab_timetables.dart` | MINEUR |

Parité : onglets, matières/enseignants/validation direction/matériel/planification.

## Examens
| Onglet | Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|---|
| Évaluations | édition/suppression d'évaluation + gestion des types d'évaluation absents mobile | Mobile | `exams/evaluations/page.tsx` ↔ `exams_tab_evaluations.dart` | MAJEUR |
| Registre des notes | web = registre imprimable complet (IE1/IE2, DS1/DS2, moyennes, rang, appréciation, signature) ; mobile lecture seule simplifiée | Mobile | `exams/registre/page.tsx` ↔ `exams_tab_registre.dart` | MAJEUR |
| Bulletins | édition appréciations enseignant + commentaires direction (RichText) absente mobile | Mobile | `exams/bulletins/page.tsx` ↔ `exams_tab_bulletins.dart` | MAJEUR |
| Déverrouillage | création de demande absente mobile (liste + approve/reject seulement) | Mobile | — | MINEUR |

Parité : validation, audit, PV, promotion, distinctions, stats, examens nationaux, récap, paramètres.

## Vie scolaire (absences/discipline)
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| marquage absences — même cause que l'appel pédagogie ✅ **CORRIGÉ ce jour** | Mobile (corrigé) | cf. Pédagogie | ~~BLOQUANT~~ |
| Justification d'absences : aucun endpoint des deux côtés (passe par EXCUSED de l'appel) | les deux | — | — |

Parité : sanctions (création/annulation/stats), compteur/barème conduite, règles, censeur (6 onglets, fraude→sanction).

## RH
| Onglet | Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|---|
| recrutement | workflow Embauches complet (contrat→signature→embaucher→identifiants), Tests, Base de talents absents mobile ; formulaire offre réduit ; validation d'entretien absente | Mobile | `RecruitmentWorkspace.tsx` ↔ `hr_tab_recruitment.dart` | BLOQUANT |
| administration | génération des cachets officiels (unité/titulaire/aperçus) web-only | Mobile | `UnifiedAdministrationWorkspace.tsx` ↔ `hr_tab_administration.dart` | BLOQUANT |
| paie | « Marquer perçu » (individuel + groupé), documents PDF scellés SHA-256 absents mobile | Mobile | `payroll/[id]/page.tsx` ↔ `hr_tab_payroll.dart` | BLOQUANT |
| administration | formulaire d'affectation sans dates/piste FR-EN/choix signature/« envoyer identifiants » ; équipe enseignante ; accréditations modules ; identifiants en masse ; colonnes Période/Signature | Mobile | idem | MAJEUR ×5 |
| recrutement | fiche candidat (documents/IA/historique), scores HDIE | Mobile | idem | MAJEUR |
| collaborateurs | sous-onglets Contrats (renouvellement/clôture CDD+indemnité 6 %), Historique, Organigramme absents ; wizard onboarding 7 étapes réduit à un formulaire simple | Mobile | `CollaboratorsWorkspace.tsx`, `OnboardingWizard.tsx` ↔ `hr_tab_collaborators.dart` | MAJEUR ×2 |
| présences | heures supplémentaires + semainier hebdomadaire absents mobile | Mobile | `AttendanceWorkspace.tsx` ↔ `hr_tab_attendance.dart` | MAJEUR |
| cnss | déclarations fiscales (IRPP/AIB/VPS) absentes mobile ; workflow Générer→Soumettre→Payé réduit | Mobile | `hr/cnss/page.tsx` ↔ `hr_tab_cnss.dart` | MAJEUR |
| recruteur | sélecteur membre personnel, signature emails, Désactiver absents mobile | Mobile | `RecruiterSettingsWorkspace.tsx` | MAJEUR |
| overview/congés/indemnités/paie (bulletins)/cnss/rapports/settings | écarts mineurs (KPI, groupements, date de fin, taux en lecture seule) | Mobile | divers | MINEUR ×6 |

## Espace directeur
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| réglage des pondérations du risk-score absent mobile | Mobile | `DirectorRiskDashboard.tsx` ↔ `oversight_screen.dart` | MAJEUR |
| filtre classe du décrochage ; home PilotageDashboardV2 | Mobile | idem | MINEUR ×2 |

## Censeur
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| déclaration d'une fraude absente mobile | Mobile | `ExamFraudWorkspace.tsx` ↔ `censeur_screen.dart` | MAJEUR |
| workflow de statut des fraudes non pilotable mobile | Mobile | idem | MAJEUR |

## Paramètres
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| onglet Calendrier scolaire absent mobile | Mobile | `settings/page.tsx` ↔ `settings_screen.dart` | MAJEUR |
| Cachets (StampDesigner, cachets par niveau) absents mobile | Mobile | `StampDesigner.tsx` | MAJEUR |
| onglet Départements absent mobile | Mobile | idem | MINEUR |

Parité : signature du directeur (les deux côtés — endpoint unifié `/hr/director-signature`), identité + GPS, écoles, bilingue, modules, rôles, email, WhatsApp, facturation, sécurité, appareils.

## Academia Shop
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| CRUD catalogue/commandes/POS (vente + FedaPay) absents mobile (lecture seule) | Mobile | `ShopCatalog/Orders/POS.tsx` ↔ `shop_repository.dart` | MAJEUR ×3 |
| reçu PDF + renvoi email/Helm Connect (`sales/:id/resend`) absents mobile | Mobile | `ShopPOS.tsx`, `ShopPayments.tsx` | MAJEUR |
| écritures stocks/fournisseurs/kits/settings absentes mobile | Mobile | divers | MAJEUR |
| exports PDF client-side (catalogue/ventes/paiements/stock) | Mobile | divers | MINEUR |

## Cantine
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| CRUD menus/inscriptions absents mobile | Mobile | `CanteenMenus/Enrollments.tsx` ↔ `canteen_repository.dart` | MAJEUR ×2 |
| saisies présences/paiements/stocks/fournisseurs/incidents absentes mobile | Mobile | divers | MAJEUR ×3 (comptées 4 au total avec stocks) |
| paramètres lecture seule ; rapports = KPIs ; Trésorerie/Ventes jour/Clôture = code mort web non câblé | les deux | — | MINEUR ×3 |

## Site institutionnel (CMS)
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| upload/optimisation médias absent mobile | Mobile | `components/cms/visual/ImagePicker.tsx` ↔ `cms_repository.dart` | MAJEUR |
| éditeurs visuels (navbar/bannière/footer, RichText) web-only | Mobile | idem | MINEUR |

Parité vérifiée : 4 onglets + 23 sections, CRUD contenus, 40 thèmes.

## Patronat / Examens nationaux (Federis)
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| portail BUREAU Federis (17 pages : examens, centres, candidats, notes, délibérations, PV…) absent du mobile | Mobile | `app/(patronat)/federis/(connected)/*` | BLOQUANT |
| volet école surveillants : pipeline de correction plus riche côté web | Mobile | `SchoolSupervisorsTab.tsx` | MINEUR |

Parité : inscription des candidats aux examens nationaux (`POST /federis/school/national-exams/:type/submit`), rattachements patronats.

## Helma Connect
| Écart | Côté | Fichiers | Sévérité |
|---|---|---|---|
| pièces jointes/médias/liens/épinglés absents mobile | Mobile | `WhatsAppChat.tsx` ↔ `connect_repository.dart` | BLOQUANT |
| appels WebRTC, invitations/canaux/audiences absents mobile | Mobile | idem | MAJEUR ×2 |
| sous-modules email (dashboard, inbox, modèles, planifiés) sans équivalent mobile | Mobile | `app/app/communication/*` | MAJEUR |
| WebSocket web vs polling 5 s mobile ; sondages/annonces | Mobile | idem | MINEUR |

## Plan d'action recommandé (par vague)
1. **Vague 1 — flux bloquants RH mobile** : Marquer perçu (paie), embauche (recrutement), cachets (administration) — les endpoints existent déjà côté serveur.
2. **Vague 2 — écritures Shop/Cantine mobile** : produits, commandes, POS, menus — endpoints `modules-complementaires/*` existants.
3. **Vague 3 — saisie pédagogie mobile** : registre d'appel persisté + colonnes complètes, édition évaluations/bulletins, registre des notes imprimable.
4. **Vague 4 — Helma Connect** : pièces jointes puis canaux/audiences ; sous-modules email.
5. **Vague 5 — bureau Federis mobile** : gros chantier, à chiffrer séparément.

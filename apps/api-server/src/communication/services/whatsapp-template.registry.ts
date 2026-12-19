/**
 * ============================================================================
 * WHATSAPP TEMPLATE REGISTRY - META BUSINESS PLATFORM (v3.0)
 * ============================================================================
 *
 * Registre des 20 templates WhatsApp pour Academia Helm — format Meta.
 *
 * ─── Version 3.1 (2026-12-18 — I3, retour promoteur) ─────────────────────
 * - ⭐ Variables NOMMÉES {{snake_case}} PARTOUT (corps ET boutons URL) :
 *   Meta REFUSE les formats positionnels {{1}}, {{2}}… (« Ce modèle contient
 *   des paramètres de variables qui ne sont pas au bon format »). Les 11
 *   corps encore positionnels ont été réécrits avec leurs noms sémantiques
 *   (bodyVariables) et les boutons URL utilisent {{subdomain}},
 *   {{whatsapp_number}} et {{phone_number}}.
 * - À l'envoi, Meta attend les paramètres en tableau ORDONNÉ (ordre
 *   d'apparition) — inchangé côté service (buildBodyParamsByName,
 *   sendViaGupshup, sendViaWhatsAppBusiness).
 * - Header TEXT court (≤ 60 caractères)
 * - Footer TEXT court "Academia Helm"
 * - 3 boutons URL par template (Meta permet jusqu'à 10 boutons par template):
 *     1. "Consulter le site" → https://{{subdomain}}.academiahelm.com
 *     2. "Discuter sur WhatsApp" → https://wa.me/{{whatsapp_number}}
 *     3. "Appeler l'école" → https://wa.me/{{phone_number}}
 * - Variables jamais en début/fin de body ni de ligne (règle Meta)
 *
 * ─── Convention de variables ────────────────────────────────────────────
 * - {{school_name}} : nom de l'école (injecté automatiquement par sendForTenant())
 * - Les autres variables métier sont fournies par le caller via callerParams
 * - callerParams doit contenir UNIQUEMENT les variables métier (sans school_name)
 * - Au moment d'envoyer à Meta Graph API, le service :
 *     1. Associe chaque callerParam à sa variable nommée (via callerVarOrder)
 *     2. Ajoute school_name = tenantIdentityProfile.schoolName
 *     3. Ajoute subdomain / whatsapp_number / phone_number (via tenant identity)
 *
 * ─── Source ───────────────────────────────────────────────────────────
 * Templates Meta v3 — 20 templates créés dans Meta Business Platform.
 * Fichier de référence : download/whatsapp-templates-meta-v3.html
 *
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';

/**
 * Représentation normalisée d'un template WhatsApp Meta (v3).
 */
export interface MetaTemplate {
  /** Nom unique du template (Meta elementName). */
  elementName: string;
  /** Catégorie Meta (UTILITY, MARKETING, AUTHENTICATION). */
  category: 'UTILITY' | 'MARKETING' | 'AUTHENTICATION';
  /** Type de template (TEXT pour l'instant). */
  templateType: 'TEXT' | 'IMAGE' | 'VIDEO' | 'DOCUMENT';
  /** Cas d'usage court (2-3 mots) pour labellisation Meta. */
  useCase: string;
  /** Module d'origine (hr, students, pedagogy, finance, discipline, communication, platform). */
  module: 'hr' | 'students' | 'pedagogy' | 'finance' | 'discipline' | 'communication' | 'platform';
  /**
   * Header TEXT court (≤ 60 caractères) — OPTIONNEL : absent si le modèle
   * Meta approuvé n'a pas d'en-tête (envoyer un composant header à un modèle
   * sans header → erreur Meta #100 Invalid parameter).
   */
  header?: string;
  /** Corps du message avec placeholders nommés {{var_name}}. */
  body: string;
  /** Footer statique (max 60 caractères). */
  footer?: string;
  /** Langue ISO 639-1 (fr par défaut). */
  language: string;
  /**
   * Liste ordonnée des variables dans le body (ex: ['parent_name', 'student_name', ...]).
   * L'ordre correspond à l'ordre d'apparition dans le body.
   * Sert à mapper callerParams (array) → variables nommées (object).
   */
  bodyVariables: string[];
  /**
   * Nombre total de variables uniques dans le body.
   * = bodyVariables.length
   */
  bodyPlaceholderCount: number;
  /**
   * Nombre de paramètres que le caller doit fournir (SANS school_name auto-injecté).
   * = bodyPlaceholderCount - 1
   */
  callerParamCount: number;
  /** Valeurs d'exemple pour validation Meta (format [val1],[val2],...). */
  sampleBody?: string;
  /** Boutons URL du template (3 boutons dynamiques). */
  buttons?: MetaTemplateButton[];
  /** Nombre de variables de boutons (toujours 3 : subdomain, whatsapp_number, phone_number). */
  buttonParamCount?: number;
}

/**
 * Bouton URL dynamique pour template Meta.
 */
export interface MetaTemplateButton {
  /** Type de bouton (toujours URL pour les boutons dynamiques). */
  type: 'URL';
  /** Texte affiché sur le bouton. */
  text: string;
  /** Template d'URL avec variable NOMMÉE {{snake_case}} (règle Meta I3 — ex. {{whatsapp_number}}). */
  urlTemplate: string;
  /** Nom logique de la variable (pour mapping). */
  varName: 'subdomain' | 'whatsapp_number' | 'phone_number';
}

/**
 * Résumé d'un template pour listage API.
 */
export interface TemplateSummary {
  elementName: string;
  useCase: string;
  category: string;
  module: string;
  bodyPlaceholderCount: number;
  callerParamCount: number;
  hasButtons: boolean;
  buttonParamCount: number;
}

// ============================================================================
// CONSTANTES
// ============================================================================

const FOOTER = 'Academia Helm';

/**
 * 3 boutons URL standard pour tous les templates.
 * ⭐ 2026-12-18 (I3 — retour promoteur) : variables de boutons NOMMÉES
 *    {{snake_case}} (Meta refuse {{1}} : « paramètres de variables qui ne
 *    sont pas au bon format »). À l'envoi, les paramètres restent un
 *    tableau ordonné (buildButtonParams : subdomain, whatsapp_number,
 *    phone_number — ordre des boutons).
 */
const BUTTONS_URL: MetaTemplateButton[] = [
  {
    type: 'URL',
    text: 'Consulter le site',
    urlTemplate: 'https://{{subdomain}}.academiahelm.com',
    varName: 'subdomain',
  },
  {
    type: 'URL',
    text: 'Discuter sur WhatsApp',
    urlTemplate: 'https://wa.me/{{whatsapp_number}}',
    varName: 'whatsapp_number',
  },
  {
    type: 'URL',
    text: "Appeler l'ecole",
    urlTemplate: 'https://wa.me/{{phone_number}}',
    varName: 'phone_number',
  },
];

// ============================================================================
// DÉFINITION DES 20 TEMPLATES (v3 - variables nommées Meta)
// ============================================================================

const TEMPLATES: MetaTemplate[] = [
  {
    elementName: 'admission_recue',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Admission confirmation',
    module: 'students',
    header: 'Accuse de reception - Admission',
    body: `Bonjour {{parent_name}},

Nous accusons reception de la demande d'admission de {{student_name}} pour l'annee scolaire {{academic_year}} en classe de {{class_name}} aupres de l'etablissement {{school_name}}.

Numero de dossier : {{file_number}}

Notre equipe pedagogique examinera votre demande dans les meilleurs delais et reviendra vers vous pour les prochaines etapes.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["parent_name", "student_name", "academic_year", "class_name", "school_name", "file_number"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[2025-2026],[CP1],[CSPEB],[ADM-2025-001]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'inscription_confirmee',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Enrollment confirmation',
    module: 'students',
    header: 'Inscription confirmee',
    body: `Bonjour {{parent_name}},

Felicitations ! L'inscription de {{student_name}} est officiellement confirmee a l'etablissement {{school_name}}.

Classe : {{class_name}}
Matricule : {{student_id}}
Annee scolaire : {{academic_year}}

Conservez precieusement ce matricule : il vous sera demande pour toute communication avec l'ecole.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["parent_name", "student_name", "school_name", "class_name", "student_id", "academic_year"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[CSPEB],[CP1],[001],[2025-2026]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'candidature_recue',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Application received',
    module: 'hr',
    header: 'Candidature recue',
    body: `Bonjour {{candidate_name}},

Nous avons bien recu votre candidature pour le poste de {{job_title}} aupres de l'etablissement {{school_name}}.

Votre profil sera examine par notre equipe de recrutement. Si votre candidature est retenue, vous serez contacte(e) pour la suite du processus.

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "job_title", "school_name"],
    bodyPlaceholderCount: 3,
    callerParamCount: 2,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Professeur de Mathematiques],[CSPEB]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'entretien_programme',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Interview scheduled',
    module: 'hr',
    header: 'Entretien programme',
    body: `Bonjour {{candidate_name}},

Un entretien est programme pour votre candidature au poste de {{job_title}} chez {{school_name}}.

Date : {{interview_date}}
Heure : {{interview_time}}
Format : {{interview_format}}
Evaluateur : {{interviewer_name}}

Lien / Contact : {{contact_link}}

Merci de confirmer votre presence.

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "job_title", "school_name", "interview_date", "interview_time", "interview_format", "interviewer_name", "contact_link"],
    bodyPlaceholderCount: 8,
    callerParamCount: 7,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Professeur de Mathematiques],[CSPEB],[15/01/2026],[10h00],[Visioconference],[M. Kossi ADANDE],[https://meet.google.com/abc-defg-hij]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'test_programme',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Test scheduled',
    module: 'hr',
    header: 'Test programme',
    body: `Bonjour {{candidate_name}},

Un test est programme pour votre candidature au poste de {{job_title}} chez {{school_name}}.

Test : {{test_name}}
Duree : {{test_duration}}
Bareme : {{test_max_score}} / Seuil de reussite : {{test_pass_score}}

Instructions : {{test_instructions}}

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "job_title", "school_name", "test_name", "test_duration", "test_max_score", "test_pass_score", "test_instructions"],
    bodyPlaceholderCount: 8,
    callerParamCount: 7,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Professeur de Mathematiques],[CSPEB],[Test de competences pedagogiques],[60 minutes],[100],[50],[Aucun document autorise]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'resultat_entretien',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Interview result',
    module: 'hr',
    header: 'Resultat entretien',
    body: `Bonjour {{candidate_name}},

Suite a votre entretien pour le poste de {{job_title}} chez {{school_name}}, nous vous informons que votre candidature est {{application_status}}.

Retour de l'evaluateur : {{interviewer_feedback}}

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "job_title", "school_name", "application_status", "interviewer_feedback"],
    bodyPlaceholderCount: 5,
    callerParamCount: 4,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Professeur de Mathematiques],[CSPEB],[retenue],[Tres bonne presentation, profil adapte au poste]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'resultat_test',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Test result',
    module: 'hr',
    header: 'Resultat test',
    body: `Bonjour {{candidate_name}},

Suite au test "{{test_name}}" pour votre candidature au poste de {{job_title}} chez {{school_name}}, votre resultat est {{test_result}}.

Score : {{test_score}} / {{test_max_score}}

Retour : {{test_feedback}}

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "test_name", "job_title", "school_name", "test_result", "test_score", "test_max_score", "test_feedback"],
    bodyPlaceholderCount: 8,
    callerParamCount: 7,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Test de competences pedagogiques],[Professeur de Mathematiques],[CSPEB],[reussi],[78],[100],[Tres bonnes reponses sur la didactique]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'embauche_confirmee',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Job offer accepted',
    module: 'hr',
    header: 'Embauche confirmee',
    body: `Bonjour {{candidate_name}},

Felicitations ! Vous etes officiellement embauche(e) chez {{school_name}} pour le poste de {{job_title}}.

Type de contrat : {{contract_type}}
Date de prise de fonction : {{start_date}}
Salaire : {{salary_amount}}

Votre contrat : {{contract_link}}

Bienvenue dans l'equipe !

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "school_name", "job_title", "contract_type", "start_date", "salary_amount", "contract_link"],
    bodyPlaceholderCount: 7,
    callerParamCount: 6,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[CSPEB],[Professeur de Mathematiques],[CDI],[01/09/2026],[350000 FCFA],[https://academiahelm.com/contract/abc123]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'contrat_signe',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Contract signed',
    module: 'hr',
    header: 'Contrat signe',
    body: `Bonjour {{employee_name}},

Votre contrat de travail chez {{school_name}} (poste : {{job_title}}) a ete signe avec succes.

Type de contrat : {{contract_type}}
Date de signature : {{signature_date}}

Telecharger : {{contract_link}}

Bienvenue definitivement dans l'equipe !

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["employee_name", "school_name", "job_title", "contract_type", "signature_date", "contract_link"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[CSPEB],[Professeur de Mathematiques],[CDI],[15/01/2026],[https://academiahelm.com/contract/abc123.pdf]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'candidature_rejetee',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Application rejected',
    module: 'hr',
    header: 'Suite candidature',
    body: `Bonjour {{candidate_name}},

Nous vous remercions de l'interet que vous portez a {{school_name}} pour le poste de {{job_title}}.

Apres examen de votre candidature, nous regrettons de vous informer que nous ne pourrons pas donner une suite favorable a votre demande.

{{rejection_message}}

Nous vous souhaitons plein de succes dans vos futures demarches.

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "school_name", "job_title", "rejection_message"],
    bodyPlaceholderCount: 4,
    callerParamCount: 3,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[CSPEB],[Professeur de Mathematiques],[Nous vous remercions de votre comprehension.]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'demande_documents',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Document request',
    module: 'hr',
    header: 'Documents a fournir',
    body: `Bonjour {{candidate_name}},

Pour finaliser votre dossier de candidature (poste : {{job_title}}) chez {{school_name}}, merci de fournir les documents suivants via le lien securise ci-dessous :

Documents requis : {{required_documents}}

Lien de televersement : {{upload_link}}
Date limite : {{deadline_date}}

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "job_title", "school_name", "required_documents", "upload_link", "deadline_date"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Professeur de Mathematiques],[CSPEB],[CV, Diplome, Casier judiciaire],[https://academiahelm.com/upload/token123],[22/01/2026]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'identifiants_connexion',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Account credentials',
    module: 'hr',
    header: 'Vos identifiants',
    body: `Bonjour {{user_name}},

Vos identifiants de connexion a la plateforme de {{school_name}} ont ete crees.

Identifiant : {{username}}
Mot de passe temporaire : {{temp_password}}
Role : {{user_role}}
Portail : {{portal_url}}

Pour des raisons de securite, veuillez changer ce mot de passe lors de votre premiere connexion.

Cordialement,
L'administration`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["user_name", "school_name", "username", "temp_password", "user_role", "portal_url"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[CSPEB],[MAT001],[TempPass2026],[Enseignant],[https://cspeb.academiahelm.com/login]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'decision_conge',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Leave decision',
    module: 'hr',
    header: 'Decision conge',
    body: `Bonjour {{employee_name}},

Votre demande de conge ({{leave_type}}) du {{start_date}} au {{end_date}} ({{leave_days}} jours) a ete {{leave_status}} chez {{school_name}}.

{{leave_comment}}

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["employee_name", "leave_type", "start_date", "end_date", "leave_days", "leave_status", "school_name", "leave_comment"],
    bodyPlaceholderCount: 8,
    callerParamCount: 7,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Conge annuel],[01/02/2026],[07/02/2026],[7],[approuvee],[CSPEB],[Bon retour parmi nous.]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'decision_heures_sup',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Overtime decision',
    module: 'hr',
    header: 'Heures supplementaires',
    body: `Bonjour {{employee_name}},

Vos heures supplementaires du {{overtime_date}} ({{overtime_hours}}h) ont ete {{overtime_status}} chez {{school_name}}.

{{overtime_comment}}

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["employee_name", "overtime_date", "overtime_hours", "overtime_status", "school_name", "overtime_comment"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[15/01/2026],[4],[validees],[CSPEB],[Ces heures seront integrees a votre prochaine paie.]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'resume_recrutement_quotidien',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Recruitment summary',
    module: 'hr',
    header: 'Recap recrutement',
    body: `Bonjour,

Resume recrutement du {{summary_date}} - {{school_name}} :

Nouvelles candidatures : {{new_applications}}
Entretiens programmes : {{scheduled_interviews}}
Entretiens realises : {{completed_interviews}}
Tests programmes : {{scheduled_tests}}
Tests realises : {{completed_tests}}
Embauches : {{hires_count}}
Rejets : {{rejections_count}}

Connectez-vous a votre espace pour le detail.

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["summary_date", "school_name", "new_applications", "scheduled_interviews", "completed_interviews", "scheduled_tests", "completed_tests", "hires_count", "rejections_count"],
    bodyPlaceholderCount: 9,
    callerParamCount: 8,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[15/01/2026],[CSPEB],[3],[2],[1],[1],[0],[1],[1]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'test_a_passer',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Test invitation',
    module: 'hr',
    header: 'Test a passer',
    body: `Bonjour {{candidate_name}},

Vous etes invite(e) a passer le test "{{test_name}}" chez {{school_name}}.

Duree : {{test_duration}} minutes
A passer avant : {{deadline_date}}

Lien du test : {{test_link}}

Bon courage !

Cordialement,
L'equipe RH`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["candidate_name", "test_name", "school_name", "test_duration", "deadline_date", "test_link"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Test de competences pedagogiques],[CSPEB],[60],[22/01/2026 23h59],[https://academiahelm.com/test/token123]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'carte_professionnelle',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Staff card ready',
    module: 'hr',
    header: 'Carte professionnelle',
    body: `Bonjour {{employee_name}},

Votre carte professionnelle de {{school_name}} est disponible.

Vous pouvez la telecharger et la presenter a votre employeur ou partenaires.

Lien : {{card_link}}

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["employee_name", "school_name", "card_link"],
    bodyPlaceholderCount: 3,
    callerParamCount: 2,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[CSPEB],[https://academiahelm.com/card/MAT001.pdf]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'soumission_document_pedago',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Document submitted',
    module: 'pedagogy',
    header: 'Soumission pedagogique',
    body: `Bonjour,

Une nouvelle soumission pedagogique a ete effectuee chez {{school_name}} :

Type : {{document_type}}
Titre : {{document_title}}
Enseignant : {{teacher_name}}
{{document_metadata}}

Connectez-vous a votre espace pour valider.

Cordialement,
La Direction pedagogique`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["school_name", "document_type", "document_title", "teacher_name", "document_metadata"],
    bodyPlaceholderCount: 5,
    callerParamCount: 4,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[CSPEB],[Fiche pedagogique],[Semaine 3 - Janvier 2026],[Erhel DEGBE],[Classe : CP1 | Matiere : Mathematiques]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'validation_document_pedago',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Document validated',
    module: 'pedagogy',
    header: 'Document valide',
    body: `Bonjour {{teacher_name}},

Votre document pedagogique "{{document_title}}" ({{document_type}}) a ete {{validation_status}} chez {{school_name}}.

{{validation_feedback}}

Connectez-vous pour consulter les details.

Cordialement,
La Direction pedagogique`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["teacher_name", "document_title", "document_type", "validation_status", "school_name", "validation_feedback"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[Semaine 3 - Janvier 2026],[Fiche pedagogique],[valide],[CSPEB],[Tres bon travail, contenus conformes au programme officiel]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
  {
    elementName: 'recapitulatif_pedagogique',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Profile summary',
    module: 'pedagogy',
    header: 'Recapitulatif pedagogique',
    body: `Bonjour {{teacher_name}},

Votre recapitulatif pedagogique ({{academic_year}}) est disponible chez {{school_name}}.

Matricule : {{teacher_id}}
Niveau : {{teaching_level}}
Heures assignees : {{assigned_hours}} / {{required_hours}} ({{workload_status}})

Le recapitulatif complet vous a ete envoye par email (avec PDF en piece jointe).

Cordialement,
La Direction pedagogique`,
    footer: FOOTER,
    language: 'fr',
    // Variables dans l'ordre d'apparition dans le body (variables nommées Meta v3)
    bodyVariables: ["teacher_name", "academic_year", "school_name", "teacher_id", "teaching_level", "assigned_hours", "required_hours", "workload_status"],
    bodyPlaceholderCount: 8,
    callerParamCount: 7,  // bodyVariables sans school_name (auto-injecté)
    sampleBody: '[Erhel DEGBE],[2025-2026],[CSPEB],[MAT001],[Primaire],[18],[24],[Sous-charge]',
    // 3 boutons URL dynamiques (subdomain, whatsapp_number, phone_number)
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 21. Reçu de paiement (Finance) ───────────────────────────────────────
  // ⭐ 2026-11-26 (retour promoteur) — signature « Le Service Comptable » :
  //    ce n'est pas la direction qui encaisse. NB : le template approuvé côté
  //    Meta doit être RE-SOUMIS avec ce nouveau libellé (sinon Meta continue
  //    d'envoyer l'ancien corps approuvé « La Direction »).
  {
    elementName: 'recu_paiement',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Payment receipt notification',
    module: 'finance',
    header: 'Recu de paiement',
    body: `Bonjour Monsieur/Madame {{parent_name}},

Nous confirmons la reception du paiement pour {{student_name}} aupres de {{school_name}}.

Recu n° : {{receipt_number}}
Montant : {{amount}} FCFA
Date : {{payment_date}}
{{balance_line}}
Le recu PDF detaille est disponible aupres de l'etablissement.

Cordialement,
Le Service Comptable`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "school_name", "receipt_number", "amount", "payment_date", "balance_line"],
    bodyPlaceholderCount: 7,
    callerParamCount: 7,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[CSPEB],[CSPEBE-R-26-00002],[10000],[05/07/2026],[Solde restant a payer : 21000 FCFA]',
    // Pas de boutons pour le moment (seront ajoutés ultérieurement)
  },

  // ─── 21-bis. Bulletin périodique (Examens — envoi WhatsApp au parent) ─────
  // ⭐ 2026-11-23 — Même pattern que 'recu_paiement' : message texte via
  //    template pré-approuvé + bulletin PDF envoyé en document WhatsApp juste
  //    après (sendDocumentViaGupshup). Le texte reste sobre/accents-free
  //    (règle Meta : pas d'accents dans les templates approuvés).
  {
    elementName: 'bulletin_periodique',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Report card notification',
    module: 'pedagogy',
    header: 'Bulletin disponible',
    body: `Bonjour Monsieur/Madame {{parent_name}},

Nous vous transmettons le bulletin de {{student_name}} ({{class_name}}) — {{period_name}}.

{{results_line}}

Le bulletin PDF, vise par le directeur et l'enseignant titulaire, est joint a ce message.

Cordialement,
La Direction de {{school_name}}`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "class_name", "period_name", "results_line", "school_name"],
    bodyPlaceholderCount: 6,
    callerParamCount: 5,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[CM1 A],[Trimestre 1],[Moyenne generale : 14,50/20],[CSPEB]',
    // Pas de boutons (le PDF est joint en document juste après le texte)
  },

  // ─── 22. Sanction disciplinaire (Vie Scolaire — Surveillant Général) ─────
  // Notifie le parent quand une sanction comportementale est saisie par le SG.
  // Différenciateur marché : aucun concurrent béninois ne notifie WhatsApp sur sanction.
  {
    elementName: 'sanction_created',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Discipline sanction parent notification',
    module: 'discipline',
    header: 'Notification de sanction',
    body: `Bonjour {{parent_name}},

Nous vous informons qu'une sanction a ete notifiee a {{student_name}} au sein de {{school_name}}.

Faute : {{fault_name}}
Heures de retenue : {{hours_attributed}}
Points deduits : {{points_deducted}}
Conduite restante : {{conduct_remaining}}/20
Date : {{sanction_date}}

Pour toute information complementaire, veuillez contacter l'etablissement.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "school_name", "fault_name", "hours_attributed", "points_deducted", "conduct_remaining", "sanction_date"],
    bodyPlaceholderCount: 8,
    callerParamCount: 8,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[CSPEB],[Retard repeté],[3],[2],[18],[05/08/2026]',
  },

  // ─── 23. Annulation de sanction (Vie Scolaire) ───────────────────────────
  // Notifie le parent quand le SG annule une sanction (avec justification).
  {
    elementName: 'sanction_cancelled',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Discipline sanction cancellation parent notification',
    module: 'discipline',
    header: 'Sanction annulee',
    body: `Bonjour {{parent_name}},

Nous vous informons que la sanction notifiee a {{student_name}} au sein de {{school_name}} a ete annulee.

Faute initiale : {{fault_name}}
Points restitues : {{points_refunded}}
Nouvelle conduite : {{new_conduct}}/20
Motif d'annulation : {{cancellation_reason}}

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "school_name", "fault_name", "points_refunded", "new_conduct", "cancellation_reason"],
    bodyPlaceholderCount: 7,
    callerParamCount: 7,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[CSPEB],[Retard repeté],[2],[20],[Erreur de saisie]',
  },

  // ─── 24. Absence enregistrée (Vie Scolaire — registre d'appel) ───────────
  // Notifie le parent quand l'élève est marqué absent par l'enseignant.
  // Template référencé par helm-connect-bridge.service.ts (notifyAbsenceCreated).
  {
    elementName: 'absence_created',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Absence parent notification',
    module: 'students',
    header: 'Absence enregistree',
    body: `Bonjour {{parent_name}},

Nous vous informons que {{student_name}} a ete marque(e) absent(e) le {{absence_date}} a {{school_name}}.

Justification : {{justification}}

Si l'absence etait prevue ou si vous disposez d'un justificatif, merci de contacter l'administration dans les plus brefs delais.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "absence_date", "school_name", "justification"],
    bodyPlaceholderCount: 5,
    callerParamCount: 4,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[07/12/2026],[CSPEB],[Rendez-vous medical]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 25. Bulletin publié (Examens & Bulletins) ───────────────────────────
  // Notifie le parent quand le bulletin de son enfant est publié.
  // Template référencé par helm-connect-bridge.service.ts (notifyBulletinPublished).
  {
    // ⭐ 2026-12-19 — aligné sur le modèle RÉEL APPROUVÉ par Meta (WABA
    //    2379627572877752) : bulletin_published, fr, UTILITY, SANS header ni
    //    boutons (un header/bouton envoyé à un modèle qui n'en a pas → erreur
    //    Meta #100 Invalid parameter). Variables POSITIONNELLES à l'envoi :
    //    {{1}}=parent_name, {{2}}=student_name, {{3}}=period_name, {{4}}=school_name.
    elementName: 'bulletin_published',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Bulletin published parent notification',
    module: 'pedagogy',
    body: `Bonjour {{parent_name}},

Le bulletin de {{student_name}} pour {{period_name}} est désormais disponible à {{school_name}}.

Vous pouvez le consulter et le télécharger depuis votre espace parent Academia Helm, rubrique Bulletin.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "period_name", "school_name"],
    bodyPlaceholderCount: 4,
    callerParamCount: 3,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[Premier trimestre 2026-2027],[CSPEB]',
  },

  // ─── 26. Examen programmé (Examens) ──────────────────────────────────────
  // Notifie le parent quand un examen/composition est programmé.
  // Template référencé par helm-connect-bridge.service.ts (notifyExamScheduled).
  {
    elementName: 'exam_scheduled',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Exam scheduled parent notification',
    module: 'pedagogy',
    header: 'Examen programme',
    body: `Bonjour {{parent_name}},

Un examen est programme a {{school_name}} pour votre enfant.

Examen : {{exam_name}}
Type : {{exam_type}}
Date : {{exam_date}}

Merci de vous assurer que votre enfant est bien prepare(e) et present(e) le jour venu.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "school_name", "exam_name", "exam_type", "exam_date"],
    bodyPlaceholderCount: 5,
    callerParamCount: 4,
    sampleBody: '[M. ADANDE],[CSPEB],[Composition du premier trimestre],[Composition],[15/12/2026]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 27. Relance scolarité niveau 1 (Finance — Recouvrement) ─────────────
  // Rappel amiable : un solde reste à régler.
  // Correspond au niveau PREMIERE_RELANCE de recovery-notification-finance.service.ts
  // (actuellement message texte libre — câblage template au prochain lot).
  {
    elementName: 'relance_scolarite_1',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Fee balance first reminder',
    module: 'finance',
    header: 'Rappel de paiement',
    body: `Bonjour {{parent_name}},

Nous vous rappelons qu'un solde reste a regler pour les frais scolaires de votre enfant a {{school_name}}.

Eleve : {{student_name}}
Classe : {{class_name}}
Frais concernes : {{fee_label}}
Solde restant : {{balance_due}} FCFA
Annee scolaire : {{academic_year_name}}

Merci de bien vouloir proceder au reglement dans les meilleurs delais. Pour toute question, contactez l'administration de l'etablissement.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "class_name", "fee_label", "balance_due", "school_name", "academic_year_name"],
    bodyPlaceholderCount: 7,
    callerParamCount: 6,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[6eme A],[Frais de scolarite - Decembre],[21 000],[CSPEB],[2026-2027]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 28. Relance scolarité niveau 2 (Finance — Recouvrement) ─────────────
  // Rappel urgent après relance 1 sans réponse.
  // Correspond au niveau DEUXIEME_RELANCE de recovery-notification-finance.service.ts.
  {
    elementName: 'relance_scolarite_2',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Fee balance urgent reminder',
    module: 'finance',
    header: 'Rappel urgent de paiement',
    body: `Bonjour {{parent_name}},

Malgre notre precedent rappel, le solde des frais scolaires de votre enfant a {{school_name}} reste impaye.

Eleve : {{student_name}}
Classe : {{class_name}}
Frais concernes : {{fee_label}}
Solde restant : {{balance_due}} FCFA
Annee scolaire : {{academic_year_name}}

Nous vous invitons a regulariser cette situation dans les plus brefs delais afin d'eviter toute mesure conservatoire (blocage de l'acces aux resultats).

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "class_name", "fee_label", "balance_due", "school_name", "academic_year_name"],
    bodyPlaceholderCount: 7,
    callerParamCount: 6,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[6eme A],[Frais de scolarite - Decembre],[21 000],[CSPEB],[2026-2027]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 29. Mise en demeure (Finance — Recouvrement, niveau final) ──────────
  // Dernier avertissement avant mesures administratives.
  // Correspond au niveau MISE_EN_DEMEURE de recovery-notification-finance.service.ts.
  {
    elementName: 'mise_en_demeure',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Final payment demand',
    module: 'finance',
    header: 'Mise en demeure finale',
    body: `Bonjour {{parent_name}},

Apres plusieurs rappels restes sans suite, nous sommes au regret de vous informer qu'une mise en demeure finale est emise par {{school_name}} pour les frais scolaires de votre enfant.

Eleve : {{student_name}}
Classe : {{class_name}}
Frais concernes : {{fee_label}}
Solde restant : {{balance_due}} FCFA
Annee scolaire : {{academic_year_name}}

Sans regularisation sous 8 jours, des mesures administratives seront engagees : suspension des services de l'etablissement et blocage de l'acces aux resultats scolaires.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "student_name", "class_name", "fee_label", "balance_due", "school_name", "academic_year_name"],
    bodyPlaceholderCount: 7,
    callerParamCount: 6,
    sampleBody: '[M. ADANDE],[Aicha ADANDE],[6eme A],[Frais de scolarite - Decembre],[21 000],[CSPEB],[2026-2027]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },

  // ─── 30. Facture d'abonnement (Plateforme → direction d'école) ───────────
  // Envoyé par la PLATEFORME Academia Helm à la direction de l'école
  // (Facturation plateforme + Abonnements initiaux). Pas d'auto-injection
  // school_name : le destinataire EST l'établissement.
  // Correspond à platform.service.ts sendInvoiceWhatsApp (actuellement texte libre).
  {
    elementName: 'facture_abonnement',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'Platform subscription invoice',
    module: 'platform',
    header: 'Facture d abonnement Academia Helm',
    body: `Bonjour {{etablissement}},

Veuillez trouver ci-apres votre facture pour votre abonnement Academia Helm.

Facture n° : {{invoice_number}}
Description : {{description}}
Montant : {{amount}} FCFA
Date d emission : {{issue_date}}
Echeance de paiement : {{due_date}}

Le reglement peut etre effectue en ligne par FedaPay ou en especes aupres de votre agent Academia Helm. Apres paiement en especes, un code d activation a 6 chiffres vous sera envoye par email pour confirmer votre abonnement.

Merci pour votre confiance.
L equipe Academia Helm`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["etablissement", "invoice_number", "description", "amount", "issue_date", "due_date"],
    bodyPlaceholderCount: 6,
    callerParamCount: 6,
    sampleBody: '[College d Enseignement General de Porto-Novo],[AH-SUB-2026-00012],[Abonnement Annuel - Plan Croissance],[180 000],[01/12/2026],[31/12/2026]',
    buttons: [
      { type: 'URL', text: 'Payer en ligne', urlTemplate: 'https://academiahelm.com', varName: 'subdomain' },
      { type: 'URL', text: 'Nous ecrire sur WhatsApp', urlTemplate: 'https://wa.me/{{whatsapp_number}}', varName: 'whatsapp_number' },
      { type: 'URL', text: 'Appeler le support', urlTemplate: 'https://wa.me/{{whatsapp_number}}', varName: 'phone_number' },
    ],
    buttonParamCount: 3,
  },

  // ─── 31. Annonce d'école (Communication) ─────────────────────────────────
  // Diffusion d'une annonce de l'établissement aux parents via l'API Cloud.
  // À câbler dans le module Communication (annonces) — contenu informatif,
  // catégorie UTILITY (Meta peut la reclasse MARKETING selon le contenu).
  {
    elementName: 'annonce_ecole',
    category: 'UTILITY',
    templateType: 'TEXT',
    useCase: 'School announcement to parents',
    module: 'communication',
    header: 'Nouvelle annonce',
    body: `Bonjour {{parent_name}},

Une nouvelle annonce a ete publiee par {{school_name}}.

Titre : {{announcement_title}}

{{announcement_body}}

Pour toute question, contactez l'administration de l'etablissement.

Cordialement,
La Direction`,
    footer: FOOTER,
    language: 'fr',
    bodyVariables: ["parent_name", "school_name", "announcement_title", "announcement_body"],
    bodyPlaceholderCount: 4,
    callerParamCount: 3,
    sampleBody: '[M. ADANDE],[CSPEB],[Reunion de parents du 20 decembre],[La reunion de parents du premier trimestre se tiendra le samedi 20 decembre a 9h dans la cour de l etablissement.]',
    buttons: BUTTONS_URL,
    buttonParamCount: 3,
  },
];

// ============================================================================
// SERVICE
// ============================================================================

@Injectable()
export class WhatsAppTemplateRegistry {
  private readonly logger = new Logger(WhatsAppTemplateRegistry.name);
  private readonly templates: Map<string, MetaTemplate> = new Map();

  constructor() {
    for (const t of TEMPLATES) {
      this.templates.set(t.elementName, t);
    }
    this.logger.log(
      `📋 ${this.templates.size} templates WhatsApp v3 chargés ` +
      `(Meta Business Platform, variables nommées, 3 boutons URL par template)`,
    );
  }

  /**
   * Récupère un template par son elementName.
   */
  get(elementName: string): MetaTemplate | undefined {
    return this.templates.get(elementName);
  }

  /**
   * Récupère un template ou lance une erreur s'il n'existe pas.
   */
  require(elementName: string): MetaTemplate {
    const t = this.templates.get(elementName);
    if (!t) {
      throw new Error(
        `Template WhatsApp inconnu: "${elementName}". ` +
          `Templates disponibles: ${Array.from(this.templates.keys()).join(', ')}`,
      );
    }
    return t;
  }

  /**
   * Liste tous les templates (résumé).
   */
  list(): TemplateSummary[] {
    return Array.from(this.templates.values()).map((t) => ({
      elementName: t.elementName,
      useCase: t.useCase,
      category: t.category,
      module: t.module,
      bodyPlaceholderCount: t.bodyPlaceholderCount,
      callerParamCount: t.callerParamCount,
      hasButtons: !!t.buttons?.length,
      buttonParamCount: t.buttonParamCount ?? 0,
    }));
  }

  /**
   * Liste les templates par module.
   */
  listByModule(module: 'hr' | 'students' | 'pedagogy' | 'finance' | 'discipline'): TemplateSummary[] {
    return this.list().filter((t) => t.module === module);
  }

  /**
   * Valide que le tableau de callerParams (SANS school_name) correspond au
   * nombre attendu.
   */
  validateCallerParams(elementName: string, callerParams: string[]): boolean {
    const t = this.get(elementName);
    if (!t) return false;
    return callerParams.length === t.callerParamCount;
  }

  /**
   * Génère le body complet avec variables nommées substituées.
   *
   * @param elementName - Nom du template
   * @param paramsByName - Objet { var_name: value } (incluant school_name)
   * @returns Body avec variables substituées
   */
  renderBody(elementName: string, paramsByName: Record<string, string>): string {
    const t = this.require(elementName);
    let rendered = t.body;
    for (const varName of t.bodyVariables) {
      const value = paramsByName[varName] ?? '';
      // Échapper les $ pour éviter interpolation dans les regex
      const safeValue = String(value).replace(/\$/g, '$$$$');
      rendered = rendered.replace(new RegExp(`\{\{${varName}\}\}`, 'g'), safeValue);
    }
    return rendered;
  }

  /**
   * Construit l'objet paramsByName pour le body à partir de callerParams.
   *
   * Le caller fournit un tableau de valeurs métier (sans school_name).
   * On mappe chaque valeur à sa variable nommée via bodyVariables,
   * en excluant 'school_name' (qui sera ajouté séparément).
   *
   * @param elementName - Nom du template
   * @param schoolName - Nom de l'école (depuis tenant_identity_profiles)
   * @param callerParams - Variables métier (sans school_name)
   * @returns Objet { school_name: '...', var1: '...', var2: '...', ... }
   */
  buildBodyParamsByName(
    elementName: string,
    schoolName: string,
    callerParams: string[],
  ): Record<string, string> {
    const t = this.require(elementName);
    if (callerParams.length !== t.callerParamCount) {
      throw new Error(
        `Nombre de callerParams incorrect pour "${elementName}": ` +
          `attendu ${t.callerParamCount}, reçu ${callerParams.length}`,
      );
    }

    const paramsByName: Record<string, string> = { school_name: schoolName };
    let callerIdx = 0;
    for (const varName of t.bodyVariables) {
      if (varName === 'school_name') continue;
      paramsByName[varName] = String(callerParams[callerIdx] ?? '');
      callerIdx++;
    }
    return paramsByName;
  }

  /**
   * Construit le tableau de paramètres pour les boutons URL.
   *
   * Ordre : [subdomain, whatsapp_number, phone_number]
   * Ces valeurs proviennent de TenantIdentityProfile + Tenant.subdomain.
   *
   * @returns Tableau [subdomain, whatsapp_number, phone_number]
   */
  buildButtonParams(branding: {
    subdomain?: string | null;
    whatsappNumber?: string | null;
    phoneNumber?: string | null;
  }): string[] {
    return [
      branding.subdomain || 'academiahelm',
      this.normalizePhone(branding.whatsappNumber) || '0000000000',
      this.normalizePhone(branding.phoneNumber) || '0000000000',
    ];
  }

  /**
   * Normalise un numéro de téléphone au format E.164 sans le '+'.
   * Ex: "+229 97 12 34 56" → "22997123456"
   * Requis par wa.me/{phone} (Meta exige E.164 sans '+').
   */
  private normalizePhone(phone: string | null | undefined): string {
    if (!phone) return '';
    return phone.replace(/[^0-9]/g, '');
  }

  /**
   * Récupère la définition des boutons d'un template.
   */
  getButtons(elementName: string): MetaTemplateButton[] {
    return this.require(elementName).buttons ?? [];
  }
}

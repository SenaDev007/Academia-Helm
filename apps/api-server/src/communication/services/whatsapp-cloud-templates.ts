/**
 * ============================================================================
 * WHATSAPP CLOUD — REGISTRE DES MODÈLES META (CDC YEHI OR Tech §10, §15.4)
 * ============================================================================
 *
 * Les 7 modèles de messages à soumettre à Meta (français). Chaque corps :
 *   - commence par le nom de l'école ({{school_name}}, injectée
 *     automatiquement), finit par le numéro de l'école ({{contact_ecole}}),
 *   - ajoute un bouton URL dynamique https://wa.me/{{whatsapp_number}}
 *     « Répondre à l'école ».
 *
 * Règles de rédaction exigées par Meta (CDC §15.4 + retour promoteur
 * 2026-12-18 « I3 ») :
 *   - ⭐ VARIABLES NOMMÉES UNIQUEMENT : minuscules + tirets bas + chiffres,
 *     entre doubles accolades — ex. {{school_name}}, {{montant}}. Les
 *     formats positionnels {{1}}, {{2}}… sont REFUSÉS par Meta (« Ce modèle
 *     contient des paramètres de variables qui ne sont pas au bon format ») ;
 *   - une variable ne commence jamais le corps et ne le termine jamais ;
 *   - texte factuel, sans formule commerciale (évite le reclassement Marketing) ;
 *   - langue fr ; noms de modèles en minuscules/chiffres/tirets bas.
 *
 * ⭐ À L'ENVOI : l'API Meta attend les paramètres en tableau POSITIONNEL dans
 *    l'ordre d'apparition des variables du corps (buildCloudSendComponents
 *    construit ce tableau depuis variableNames).
 *
 * Le coût en crédits suit la catégorie (CDC §3) :
 *   UTILITY = 1 crédit, MARKETING = 6 crédits, AUTHENTICATION = 1 crédit.
 * ============================================================================
 */

/** Catégories Meta reconnues. */
export type WhatsappCategory = 'UTILITY' | 'MARKETING' | 'AUTHENTICATION';

export interface CloudTemplateDef {
  /** Clé interne stable utilisée par les modules appelants. */
  templateKey: string;
  /** Nom du modèle tel qu'approuvé dans WhatsApp Manager. */
  metaName: string;
  language: string;
  category: WhatsappCategory;
  /** 1 crédit (Utility/Authentication) ou 6 crédits (Marketing). */
  creditCost: number;
  /** Corps avec variables nommées {{snake_case}}. */
  bodyText: string;
  /** Noms des variables dans l'ordre d'apparition (= variableNames). */
  bodyVariables: string[];
  /**
   * Noms SÉMANTIQUES des variables dans l'ordre d'apparition.
   * Les modules appelants passent ces clés-là (ex. { montant, eleve, numero_recu }) ;
   * `school_name` (1ʳᵉ var) et `contact_ecole` (dernière var) sont injectés
   * automatiquement par le service central (CDC §10 : le corps commence par le
   * nom de l'école et finit par son numéro).
   */
  variableNames: string[];
  /** Bouton URL dynamique — le paramètre est le suffixe wa.me de l'école. */
  buttonUrl: string;
  buttonText: string;
  /** Valeurs d'exemple réalistes (exigées par Meta à la création). */
  example: string[];
  /** Payload de création du modèle (POST /{WABA_ID}/message_templates). */
  metaCreationPayload: Record<string, any>;
}

/** Numéro de téléphone d'école fictif pour les exemples Meta (Aucun indicatif en dur ailleurs). */
const EXAMPLE_SCHOOL_PHONE_DISPLAY = '+229 01 97 00 00 00';
const EXAMPLE_SCHOOL_PHONE_SUFFIX = '2290197000000';

/** Bouton URL « Répondre à l'école » — variable nommée (règle Meta I3). */
const BUTTON_REPLY_URL = 'https://wa.me/{{whatsapp_number}}';
const BUTTON_REPLY_TEXT = "Répondre à l'école";

/**
 * Construit le payload de création Meta standard : BODY + bouton URL wa.me.
 */
function buildMetaPayload(
  name: string,
  language: string,
  category: WhatsappCategory,
  bodyText: string,
  example: string[],
  buttonUrl: string,
  buttonText: string,
): Record<string, any> {
  return {
    name,
    language,
    category,
    components: [
      {
        type: 'BODY',
        text: bodyText,
        example: { body_text: [example] },
      },
      {
        type: 'BUTTONS',
        buttons: [
          {
            type: 'URL',
            text: buttonText,
            url: buttonUrl,
            example: [EXAMPLE_SCHOOL_PHONE_SUFFIX],
          },
        ],
      },
    ],
  };
}

/**
 * ⭐ 2026-12-18 (I3) — Extrait les variables NOMMÉES {{snake_case}} d'un
 * corps, dans l'ordre de (première) apparition. Meta refuse les formats
 * positionnels {{1}}..{{N}} (« paramètres de variables qui ne sont pas au
 * bon format ») : les corps du catalogue n'utilisent PLUS que des noms
 * minuscules + tirets bas + chiffres.
 */
function extractVariables(bodyText: string): string[] {
  const names: string[] = [];
  const re = /\{\{([a-z0-9_]+)\}\}/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(bodyText)) !== null) {
    if (!names.includes(m[1])) names.push(m[1]);
  }
  return names;
}

/* ────────────────────────────────────────────────────────────────────────────
 * Définition des 7 modèles du CDC §10 — variables nommées (I3)
 * ──────────────────────────────────────────────────────────────────────────── */

export const WHATSAPP_CLOUD_TEMPLATES: CloudTemplateDef[] = [
  {
    templateKey: 'recu_paiement_scolarite',
    metaName: 'recu_paiement_scolarite',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    // Corps EXACT imposé par le CDC §15.4 (5 variables nommées).
    bodyText:
      "Bonjour, {{school_name}} confirme la réception de {{montant}} FCFA pour {{eleve}}. Reçu n° {{numero_recu}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} confirme la réception de {{montant}} FCFA pour {{eleve}}. Reçu n° {{numero_recu}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'montant', 'eleve', 'numero_recu', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: ['École Les Étoiles', '25 000', 'Aïcha K.', 'REC-2026-0142', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'recu_paiement_scolarite',
      'fr',
      'UTILITY',
      "Bonjour, {{school_name}} confirme la réception de {{montant}} FCFA pour {{eleve}}. Reçu n° {{numero_recu}}. Contact de l'école : {{contact_ecole}}. Merci.",
      ['École Les Étoiles', '25 000', 'Aïcha K.', 'REC-2026-0142', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
  {
    templateKey: 'rappel_echeance_scolarite',
    metaName: 'rappel_echeance_scolarite',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{school_name}} vous informe que l'échéance de scolarité de {{eleve}} approche. Montant restant : {{montant_restant}} FCFA. Date limite : {{date_limite}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} vous informe que l'échéance de scolarité de {{eleve}} approche. Montant restant : {{montant_restant}} FCFA. Date limite : {{date_limite}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'montant_restant', 'date_limite', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: ['École Les Étoiles', 'Aïcha K.', '15 000', '30/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'rappel_echeance_scolarite',
      'fr',
      'UTILITY',
      "Bonjour, {{school_name}} vous informe que l'échéance de scolarité de {{eleve}} approche. Montant restant : {{montant_restant}} FCFA. Date limite : {{date_limite}}. Contact de l'école : {{contact_ecole}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', '15 000', '30/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
  {
    templateKey: 'absence_eleve',
    metaName: 'absence_eleve',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{school_name}} signale l'absence de {{eleve}} enregistrée le {{date_absence}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} signale l'absence de {{eleve}} enregistrée le {{date_absence}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'date_absence', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: ['École Les Étoiles', 'Aïcha K.', '15/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'absence_eleve',
      'fr',
      'UTILITY',
      "Bonjour, {{school_name}} signale l'absence de {{eleve}} enregistrée le {{date_absence}}. Contact de l'école : {{contact_ecole}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', '15/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
  {
    // ⭐ 2026-12-19 — modèle RÉEL APPROUVÉ par Meta (WABA 2379627572877752,
    //    qualité GREEN) : bulletin_published (fr, UTILITY, variables
    //    POSITIONNELLES {{1}}..{{4}}, SANS header ni boutons ni footer).
    //    RÈGLE META (prouvée par sondes A/B du 19/12) : les modèles FR à
    //    variables NOMMÉES {{snake_case}} sont rejetés INSTANTANÉMENT — les
    //    metaCreationPayload soumis à Meta restent donc POSITIONNELS ; les noms
    //    sémantiques (parent_name…) servent uniquement au mapping interne
    //    (bodyVariables → ordre des paramètres positionnels à l'envoi).
    templateKey: 'bulletin_published',
    metaName: 'bulletin_published',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour {{parent_name}},\n\nLe bulletin de {{student_name}} pour {{period_name}} est désormais disponible à {{school_name}}.\n\nVous pouvez le consulter et le télécharger depuis votre espace parent Academia Helm, rubrique Bulletin.\n\nCordialement,\nLa Direction",
    bodyVariables: ['parent_name', 'student_name', 'period_name', 'school_name'],
    variableNames: ['parent_name', 'student_name', 'period_name', 'school_name'],
    // Pas de bouton : le modèle Meta approuvé n'en contient aucun —
    // buildCloudSendComponents n'émet le composant button QUE si buttonUrl
    // est non vide (sinon erreur Meta #100 Invalid parameter).
    buttonUrl: '',
    buttonText: '',
    example: ['M. ADANDE', 'Aicha ADANDE', 'Premier trimestre 2026-2027', 'Academia Helm'],
    metaCreationPayload: {
      name: 'bulletin_published',
      language: 'fr',
      category: 'UTILITY',
      components: [
        {
          type: 'BODY',
          text: 'Bonjour {{1}},\n\nLe bulletin de {{2}} pour {{3}} est désormais disponible à {{4}}.\n\nVous pouvez le consulter et le télécharger depuis votre espace parent Academia Helm, rubrique Bulletin.\n\nCordialement,\nLa Direction',
          example: {
            body_text: [['M. ADANDE', 'Aicha ADANDE', 'Premier trimestre 2026-2027', 'Academia Helm']],
          },
        },
      ],
    },
  },
  {
    // ⭐ déc. 2026 (demande promoteur) — IDENTIFIANTS DU COMPTE PARENT :
    //    l'onglet Famille → « Création de compte » envoie les informations de
    //    connexion (portail + identifiant + mot de passe) par l'API Cloud
    //    WhatsApp Business (canal PREMIER, remplace le SMS Termii devenu
    //    inopérant) — même chaîne que bulletin_disponible.
    templateKey: 'compte_parent_identifiants',
    metaName: 'compte_parent_identifiants',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{school_name}} informe que le compte parent de {{eleve}} est actif. Portail : {{portail}}. Identifiant : {{identifiant}}. Mot de passe : {{mot_de_passe}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} informe que le compte parent de {{eleve}} est actif. Portail : {{portail}}. Identifiant : {{identifiant}}. Mot de passe : {{mot_de_passe}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'portail', 'identifiant', 'mot_de_passe', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: [
      'École Les Étoiles',
      'Aïcha K.',
      'https://demo.academiahelm.com/login?portal=parent',
      '01 97 00 00 00',
      'soleil42',
      EXAMPLE_SCHOOL_PHONE_DISPLAY,
    ],
    metaCreationPayload: buildMetaPayload(
      'compte_parent_identifiants',
      'fr',
      'UTILITY',
      "Bonjour, {{school_name}} informe que le compte parent de {{eleve}} est actif. Portail : {{portail}}. Identifiant : {{identifiant}}. Mot de passe : {{mot_de_passe}}. Contact de l'école : {{contact_ecole}}. Merci.",
      [
        'École Les Étoiles',
        'Aïcha K.',
        'https://demo.academiahelm.com/login?portal=parent',
        '01 97 00 00 00',
        'soleil42',
        EXAMPLE_SCHOOL_PHONE_DISPLAY,
      ],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
  {
    templateKey: 'note_publiee',
    metaName: 'note_publiee',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{school_name}} informe qu'une nouvelle note a été publiée pour {{eleve}} en {{matiere}}. Note obtenue : {{note}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} informe qu'une nouvelle note a été publiée pour {{eleve}} en {{matiere}}. Note obtenue : {{note}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'matiere', 'note', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: ['École Les Étoiles', 'Aïcha K.', 'Mathématiques', '14,5/20', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'note_publiee',
      'fr',
      'UTILITY',
      "Bonjour, {{school_name}} informe qu'une nouvelle note a été publiée pour {{eleve}} en {{matiere}}. Note obtenue : {{note}}. Contact de l'école : {{contact_ecole}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', 'Mathématiques', '14,5/20', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
  {
    templateKey: 'annonce_ecole',
    metaName: 'annonce_ecole',
    language: 'fr',
    category: 'MARKETING',
    creditCost: 6,
    bodyText:
      "Bonjour, {{school_name}} vous informe : {{annonce}}. Contact de l'école : {{contact_ecole}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{school_name}} vous informe : {{annonce}}. Contact de l'école : {{contact_ecole}}. Merci.",
    ),
    variableNames: ['school_name', 'annonce', 'contact_ecole'],
    buttonUrl: BUTTON_REPLY_URL,
    buttonText: BUTTON_REPLY_TEXT,
    example: ['École Les Étoiles', 'Réunion de parents le 20/10/2026 à 10 h dans la cour de l\u2019école', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'annonce_ecole',
      'fr',
      'MARKETING',
      "Bonjour, {{school_name}} vous informe : {{annonce}}. Contact de l'école : {{contact_ecole}}. Merci.",
      ['École Les Étoiles', 'Réunion de parents le 20/10/2026 à 10 h dans la cour de l\u2019école', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      BUTTON_REPLY_URL,
      BUTTON_REPLY_TEXT,
    ),
  },
];

/** Retrouve une définition de modèle par sa clé. */
export function getCloudTemplate(templateKey: string): CloudTemplateDef | undefined {
  return WHATSAPP_CLOUD_TEMPLATES.find((t) => t.templateKey === templateKey);
}

/**
 * Construit les `components` d'un appel d'envoi Meta pour un modèle du registre.
 * ⭐ I3 : les corps portent des variables NOMMÉES — l'API d'envoi Meta attend
 * les paramètres en tableau POSITIONNEL dans l'ordre d'apparition.
 * @param variables valeurs indexées par nom de variable (school_name, montant…)
 * @param schoolPhoneSuffix numéro de l'école sans « + » (paramètre du bouton wa.me)
 */
export function buildCloudSendComponents(
  def: CloudTemplateDef,
  variables: Record<string, string>,
  schoolPhoneSuffix: string,
): Record<string, any>[] {
  const parameters = def.bodyVariables.map((name, idx) => {
    const value =
      variables[name]
      ?? variables[`var_${idx + 1}`]
      ?? variables[String(idx + 1)]
      ?? '';
    return { type: 'text', text: value };
  });
  const components: Record<string, any>[] = [
    { type: 'body', parameters },
  ];
  if (def.buttonUrl) {
    components.push({
      type: 'button',
      sub_type: 'url',
      index: '0',
      parameters: [{ type: 'text', text: schoolPhoneSuffix }],
    });
  }
  return components;
}

/**
 * Rend le corps du modèle avec les variables pour l'aperçu/audit (message du log).
 * ⭐ I3 : substitution des variables NOMMÉES {{snake_case}}.
 */
export function renderCloudTemplateBody(def: CloudTemplateDef, variables: Record<string, string>): string {
  let out = def.bodyText;
  def.bodyVariables.forEach((name, idx) => {
    const value =
      variables[name]
      ?? variables[`var_${idx + 1}`]
      ?? variables[String(idx + 1)]
      ?? '';
    const safeValue = String(value).replace(/\$/g, '$$$$');
    out = out.split(`{{${name}}}`).join(safeValue);
  });
  return out;
}

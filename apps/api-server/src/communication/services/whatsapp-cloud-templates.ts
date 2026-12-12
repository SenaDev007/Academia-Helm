/**
 * ============================================================================
 * WHATSAPP CLOUD — REGISTRE DES MODÈLES META (CDC YEHI OR Tech §10, §15.4)
 * ============================================================================
 *
 * Les 6 modèles de messages à soumettre à Meta (français). Chaque corps :
 *   - commence par le nom de l'école (variable 1, injectée automatiquement),
 *   - finit par le numéro de l'école,
 *   - ajoute un bouton URL dynamique https://wa.me/{{1}} « Répondre à l'école ».
 *
 * Règles de rédaction exigées par Meta (CDC §15.4) :
 *   - une variable ne commence jamais le corps et ne le termine jamais ;
 *   - texte factuel, sans formule commerciale (évite le reclassement Marketing) ;
 *   - langue fr ; noms de modèles en minuscules/chiffres/tirets bas.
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
  /** Corps avec variables positionnelles {{1}}..{{N}}. */
  bodyText: string;
  /** Noms de variables dans l'ordre d'apparition (rendu + docs). */
  bodyVariables: string[];
  /**
   * Noms SÉMANTIQUES des variables dans l'ordre positionnel {{1}}..{{N}}.
   * Les modules appelants passent ces clés-là (ex. { montant, eleve, numero_recu }) ;
   * `school_name` (var 1) et `contact_ecole` (dernière var) sont injectés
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

/** Compte les variables {{n}} d'un corps Meta. */
function extractVariables(bodyText: string): string[] {
  const names: string[] = [];
  let i = 1;
  while (bodyText.includes(`{{${i}}}`)) {
    names.push(`var_${i}`);
    i += 1;
  }
  return names;
}

/* ────────────────────────────────────────────────────────────────────────────
 * Définition des 6 modèles du CDC §10
 * ──────────────────────────────────────────────────────────────────────────── */

export const WHATSAPP_CLOUD_TEMPLATES: CloudTemplateDef[] = [
  {
    templateKey: 'recu_paiement_scolarite',
    metaName: 'recu_paiement_scolarite',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    // Corps EXACT imposé par le CDC §15.4 (5 variables).
    bodyText:
      "Bonjour, {{1}} confirme la réception de {{2}} FCFA pour {{3}}. Reçu n° {{4}}. Contact de l'école : {{5}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} confirme la réception de {{2}} FCFA pour {{3}}. Reçu n° {{4}}. Contact de l'école : {{5}}. Merci.",
    ),
    variableNames: ['school_name', 'montant', 'eleve', 'numero_recu', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: ['École Les Étoiles', '25 000', 'Aïcha K.', 'REC-2026-0142', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'recu_paiement_scolarite',
      'fr',
      'UTILITY',
      "Bonjour, {{1}} confirme la réception de {{2}} FCFA pour {{3}}. Reçu n° {{4}}. Contact de l'école : {{5}}. Merci.",
      ['École Les Étoiles', '25 000', 'Aïcha K.', 'REC-2026-0142', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
  {
    templateKey: 'rappel_echeance_scolarite',
    metaName: 'rappel_echeance_scolarite',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{1}} vous informe que l'échéance de scolarité de {{2}} approche. Montant restant : {{3}} FCFA. Date limite : {{4}}. Contact de l'école : {{5}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} vous informe que l'échéance de scolarité de {{2}} approche. Montant restant : {{3}} FCFA. Date limite : {{4}}. Contact de l'école : {{5}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'montant_restant', 'date_limite', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: ['École Les Étoiles', 'Aïcha K.', '15 000', '30/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'rappel_echeance_scolarite',
      'fr',
      'UTILITY',
      "Bonjour, {{1}} vous informe que l'échéance de scolarité de {{2}} approche. Montant restant : {{3}} FCFA. Date limite : {{4}}. Contact de l'école : {{5}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', '15 000', '30/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
  {
    templateKey: 'absence_eleve',
    metaName: 'absence_eleve',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{1}} signale l'absence de {{2}} enregistrée le {{3}}. Contact de l'école : {{4}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} signale l'absence de {{2}} enregistrée le {{3}}. Contact de l'école : {{4}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'date_absence', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: ['École Les Étoiles', 'Aïcha K.', '15/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'absence_eleve',
      'fr',
      'UTILITY',
      "Bonjour, {{1}} signale l'absence de {{2}} enregistrée le {{3}}. Contact de l'école : {{4}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', '15/09/2026', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
  {
    templateKey: 'bulletin_disponible',
    metaName: 'bulletin_disponible',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour Monsieur/Madame, {{1}} vous informe que le bulletin de la période {{2}} de {{3}} est disponible. Téléchargez-le ici : {{4}}. Contact de l'école : {{5}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour Monsieur/Madame, {{1}} vous informe que le bulletin de la période {{2}} de {{3}} est disponible. Téléchargez-le ici : {{4}}. Contact de l'école : {{5}}. Merci.",
    ),
    variableNames: ['school_name', 'periode', 'eleve', 'lien_bulletin', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: [
      'École Les Étoiles',
      'Trimestre 1',
      'Aïcha K.',
      'https://demo.academiahelm.com/bulletin/abc123def456',
      EXAMPLE_SCHOOL_PHONE_DISPLAY,
    ],
    metaCreationPayload: buildMetaPayload(
      'bulletin_disponible',
      'fr',
      'UTILITY',
      "Bonjour Monsieur/Madame, {{1}} vous informe que le bulletin de la période {{2}} de {{3}} est disponible. Téléchargez-le ici : {{4}}. Contact de l'école : {{5}}. Merci.",
      [
        'École Les Étoiles',
        'Trimestre 1',
        'Aïcha K.',
        'https://demo.academiahelm.com/bulletin/abc123def456',
        EXAMPLE_SCHOOL_PHONE_DISPLAY,
      ],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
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
      "Bonjour, {{1}} informe que le compte parent de {{2}} est actif. Portail : {{3}}. Identifiant : {{4}}. Mot de passe : {{5}}. Contact de l'école : {{6}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} informe que le compte parent de {{2}} est actif. Portail : {{3}}. Identifiant : {{4}}. Mot de passe : {{5}}. Contact de l'école : {{6}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'portail', 'identifiant', 'mot_de_passe', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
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
      "Bonjour, {{1}} informe que le compte parent de {{2}} est actif. Portail : {{3}}. Identifiant : {{4}}. Mot de passe : {{5}}. Contact de l'école : {{6}}. Merci.",
      [
        'École Les Étoiles',
        'Aïcha K.',
        'https://demo.academiahelm.com/login?portal=parent',
        '01 97 00 00 00',
        'soleil42',
        EXAMPLE_SCHOOL_PHONE_DISPLAY,
      ],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
  {
    templateKey: 'note_publiee',
    metaName: 'note_publiee',
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText:
      "Bonjour, {{1}} informe qu'une nouvelle note a été publiée pour {{2}} en {{3}}. Note obtenue : {{4}}. Contact de l'école : {{5}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} informe qu'une nouvelle note a été publiée pour {{2}} en {{3}}. Note obtenue : {{4}}. Contact de l'école : {{5}}. Merci.",
    ),
    variableNames: ['school_name', 'eleve', 'matiere', 'note', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: ['École Les Étoiles', 'Aïcha K.', 'Mathématiques', '14,5/20', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'note_publiee',
      'fr',
      'UTILITY',
      "Bonjour, {{1}} informe qu'une nouvelle note a été publiée pour {{2}} en {{3}}. Note obtenue : {{4}}. Contact de l'école : {{5}}. Merci.",
      ['École Les Étoiles', 'Aïcha K.', 'Mathématiques', '14,5/20', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
  {
    templateKey: 'annonce_ecole',
    metaName: 'annonce_ecole',
    language: 'fr',
    category: 'MARKETING',
    creditCost: 6,
    bodyText:
      "Bonjour, {{1}} vous informe : {{2}}. Contact de l'école : {{3}}. Merci.",
    bodyVariables: extractVariables(
      "Bonjour, {{1}} vous informe : {{2}}. Contact de l'école : {{3}}. Merci.",
    ),
    variableNames: ['school_name', 'annonce', 'contact_ecole'],
    buttonUrl: 'https://wa.me/{{1}}',
    buttonText: "Répondre à l'école",
    example: ['École Les Étoiles', 'Réunion de parents le 20/10/2026 à 10 h dans la cour de l\u2019école', EXAMPLE_SCHOOL_PHONE_DISPLAY],
    metaCreationPayload: buildMetaPayload(
      'annonce_ecole',
      'fr',
      'MARKETING',
      "Bonjour, {{1}} vous informe : {{2}}. Contact de l'école : {{3}}. Merci.",
      ['École Les Étoiles', 'Réunion de parents le 20/10/2026 à 10 h dans la cour de l\u2019école', EXAMPLE_SCHOOL_PHONE_DISPLAY],
      'https://wa.me/{{1}}',
      "Répondre à l'école",
    ),
  },
];

/** Retrouve une définition de modèle par sa clé. */
export function getCloudTemplate(templateKey: string): CloudTemplateDef | undefined {
  return WHATSAPP_CLOUD_TEMPLATES.find((t) => t.templateKey === templateKey);
}

/**
 * Construit les `components` d'un appel d'envoi Meta pour un modèle du registre.
 * @param variables valeurs indexées par nom de variable (var_1, var_2…) ou positionnel (1, 2…)
 * @param schoolPhoneSuffix numéro de l'école sans « + » (paramètre du bouton wa.me)
 */
export function buildCloudSendComponents(
  def: CloudTemplateDef,
  variables: Record<string, string>,
  schoolPhoneSuffix: string,
): Record<string, any>[] {
  const parameters = def.bodyVariables.map((name, idx) => {
    const semantic = def.variableNames?.[idx];
    const value =
      (semantic ? variables[semantic] : undefined)
      ?? variables[name]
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
 */
export function renderCloudTemplateBody(def: CloudTemplateDef, variables: Record<string, string>): string {
  let out = def.bodyText;
  def.bodyVariables.forEach((name, idx) => {
    const semantic = def.variableNames?.[idx];
    const value =
      (semantic ? variables[semantic] : undefined)
      ?? variables[name]
      ?? variables[String(idx + 1)]
      ?? '';
    out = out.split(`{{${idx + 1}}}`).join(value);
  });
  return out;
}

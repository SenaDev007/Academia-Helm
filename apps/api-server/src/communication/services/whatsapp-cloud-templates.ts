/**
 * ============================================================================
 * WHATSAPP CLOUD — REGISTRE DES MODÈLES META (catalogue v2.1 du promoteur)
 * ============================================================================
 * ⭐ 2026-12-20 — GÉNÉRÉ depuis Templates_WhatsApp_Cloud_API_Meta_Academia_Helm
 * _v2.1.docx (33 fiches ; n°32 code_verification = AUTHENTICATION/OTP optionnel,
 * non soumis — format OTP non supporté par l'endpoint de création).
 *
 * Conformité aux fiches v2.1 :
 *   - corps TELS QUELS du document (français accentué, apostrophes droites) ;
 *   - EN-TÊTES : texte du document, SAUF recu_paiement / recu_boutique /
 *     bulletin_published qui portent un PDF JOINT (header DOCUMENT — Meta
 *     n'accepte qu'UN header : le document remplace l'en-tête texte) ;
 *   - BOUTON unique « Consulter le site » : Meta exige la variable en FIN
 *     d'URL (« not a valid URI » sur {{sous-domaine}}.academiahelm.com) → le
 *     bouton pointe vers https://app.academiahelm.com/s/{{1}} qui redirige
 *     vers https://<sous-domaine>.academiahelm.com (next.config.js) ;
 *   - BLOC CONTACT école en fin de corps (school_whatsapp_link +
 *     school_phone_number) injecté automatiquement par le service central ;
 *   - FOOTER « Academia Helm | plateforme de pilotage d'établissement »
 *     (consigne promoteur 20/12 — remplace « Academia Helm » du doc) ;
 *   - ÉLÉMENTS CLÉS EN GRAS *...* (consigne promoteur 20/12).
 *
 * ⚠ VARIABLES : Meta REJETE INSTANTANÉMENT tout modèle FR à variables nommées
 *   {{snake_case}} (5 rejets <15 s prouvés : bulletin_publie, notif_bulletin_sco,
 *   bull_mkt_test, compte_parent_identifiants, acces_compte_parent). Les
 *   metaCreationPayload sont donc POSITIONNELS {{1}}..{{N}} ; les noms
 *   sémantiques des fiches (parent_name, student_name…) restent le contrat des
 *   modules appelants (bodyVariables → ordre positionnel à l'envoi).
 *
 * bulletin_published et annonce_ecole : modèles DÉJÀ APPROUVÉS sous le même
 * nom → mis à jour via POST /settings/whatsapp/edit-template (repasse PENDING).
 *
 * À l'ENVOI : buildCloudSendComponents construit header (PDF si DOCUMENT,
 * handle fourni par l'appelant via __header_document_handle), body (paramètres
 * positionnels) et bouton (sous-domaine). Injectées automatiquement :
 * school_name, contact_ecole, school_whatsapp_link, school_phone_number,
 * school_subdomain.
 * ============================================================================
 */

/** Catégories Meta reconnues. */
export type WhatsappCategory = 'UTILITY' | 'MARKETING' | 'AUTHENTICATION';

export interface CloudTemplateDef {
  /** Clé interne stable utilisée par les modules appelants. */
  templateKey: string;
  /** Nom du modèle tel qu'approuvé dans WhatsApp Manager (fiche v2.1). */
  metaName: string;
  language: string;
  category: WhatsappCategory;
  /** 1 crédit (Utility) ou 6 crédits (Marketing). */
  creditCost: number;
  /** Corps avec variables POSITIONNELLES {{1}}..{{N}} (+ gras *...*). */
  bodyText: string;
  /** Noms SÉMANTIQUES des variables (fiches v2.1) dans l'ordre {{1}}..{{N}}. */
  bodyVariables: string[];
  /** Alias historique de bodyVariables. */
  variableNames: string[];
  /** Type d'en-tête soumis à Meta. */
  headerType: 'NONE' | 'TEXT' | 'DOCUMENT';
  /** En-tête texte du doc v2.1 (substitué par le PDF quand DOCUMENT). */
  headerDocLabel?: string;
  footerText?: string;
  /** Bouton URL standard v2 (variable = sous-domaine de l'école). */
  buttonUrl: string;
  buttonText: string;
  /** Valeurs d'exemple réalistes (exigées par Meta à la création). */
  example: string[];
  /** Payload de création du modèle (POST /{WABA_ID}/message_templates). */
  metaCreationPayload: Record<string, any>;
}

/** Footer standard demandé par le promoteur (2026-12-20) — 54 caractères. */
const STANDARD_FOOTER = 'Academia Helm | plateforme de pilotage d\u2019établissement';

/** Bouton URL standard v2 — variable en FIN d'URL (contrainte Meta). */
const BUTTON_CONSULTER = {
  type: 'URL',
  text: 'Consulter le site',
  url: 'https://app.academiahelm.com/s/{{1}}',
  example: ['cspeb'],
};

/** Payload de création standard : HEADER + BODY + FOOTER + BOUTON. */
function buildMetaPayload(
  name: string,
  language: string,
  category: WhatsappCategory,
  headerType: 'NONE' | 'TEXT' | 'DOCUMENT',
  headerText: string,
  bodyText: string,
  example: string[],
  withButton: boolean,
): Record<string, any> {
  const components: Record<string, any>[] = [];
  if (headerType === 'TEXT' && headerText) {
    components.push({ type: 'HEADER', format: 'TEXT', text: headerText });
  } else if (headerType === 'DOCUMENT') {
    // header_handle : échantillon PDF uploadé à la soumission (uploadMetaMedia).
    components.push({ type: 'HEADER', format: 'DOCUMENT', example: { header_handle: ['<échantillon PDF uploadé>'] } });
  }
  components.push({ type: 'BODY', text: bodyText, example: { body_text: [example] } });
  components.push({ type: 'FOOTER', text: STANDARD_FOOTER });
  if (withButton) components.push({ type: 'BUTTONS', buttons: [BUTTON_CONSULTER] });
  return { name, language, category, components };
}

export const WHATSAPP_CLOUD_TEMPLATES: CloudTemplateDef[] = [
  {
    // 📄 PDF JOINT (header DOCUMENT — Meta : 1 header max, remplace l'en-tête texte « Reçu de paiement »).
    // ⭐ 2026-12-20 : bascule metaName → recu_paiement_pdf (Meta : un modèle
    //    approuvé ne peut pas être édité pour AJOUTER un header DOCUMENT —
    //    erreur 2388124 verrou 24 h → recréation sous un nouveau nom,
    //    APPROVED le 20/12 sur WABA 2379627572877752, corps identique).
    templateKey: "recu_paiement",
    metaName: "recu_paiement_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n\nNous confirmons la réception de votre paiement à {{2}}.\n\nReçu n° : {{3}}\nDate : {{4}}\nMode de paiement : {{5}}\nÉlève : *{{6}}* ({{7}})\n\nFrais d'inscription / réinscription : {{8}} FCFA\nFrais de scolarité : {{9}} FCFA\nRéduction accordée : {{10}}\nNet à payer : *{{11}}* FCFA\nMontant payé ce jour : *{{12}}* FCFA\nSolde restant : *{{13}}* FCFA\n\nAchats Academia Shop encaissés avec ce paiement : {{14}}\n\nLe reçu PDF officiel détaillé est disponible dans votre espace parent Academia Helm.\n\nWhatsApp de l'école : {{15}}\nAppeler l'école : {{16}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "receipt_number", "payment_date", "payment_method", "student_name", "class_name", "registration_fee", "tuition_total", "discount_amount", "total_due", "amount_paid", "balance_after", "shop_summary", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "receipt_number", "payment_date", "payment_method", "student_name", "class_name", "registration_fee", "tuition_total", "discount_amount", "total_due", "amount_paid", "balance_after", "shop_summary", "school_whatsapp_link", "school_phone_number"],
    headerType: 'DOCUMENT',
    headerDocLabel: "Reçu de paiement",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "CSPEBE-R-26-00002", "18/12/2026", "Espèces", "Aicha ADANDE", "6ème A", "15 000", "160 000", "20 000", "155 000", "70 500", "105 000", "2 kits scolaires (10 000 FCFA), 3 manuels scolaires (10 500 FCFA) - total boutique 20 500 FCFA", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("recu_paiement_v2", 'fr', 'UTILITY', 'DOCUMENT', "Reçu de paiement", "Bonjour Mme/M. {{1}},\n\nNous confirmons la réception de votre paiement à {{2}}.\n\nReçu n° : {{3}}\nDate : {{4}}\nMode de paiement : {{5}}\nÉlève : *{{6}}* ({{7}})\n\nFrais d'inscription / réinscription : {{8}} FCFA\nFrais de scolarité : {{9}} FCFA\nRéduction accordée : {{10}}\nNet à payer : *{{11}}* FCFA\nMontant payé ce jour : *{{12}}* FCFA\nSolde restant : *{{13}}* FCFA\n\nAchats Academia Shop encaissés avec ce paiement : {{14}}\n\nLe reçu PDF officiel détaillé est disponible dans votre espace parent Academia Helm.\n\nWhatsApp de l'école : {{15}}\nAppeler l'école : {{16}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "CSPEBE-R-26-00002", "18/12/2026", "Espèces", "Aicha ADANDE", "6ème A", "15 000", "160 000", "20 000", "155 000", "70 500", "105 000", "2 kits scolaires (10 000 FCFA), 3 manuels scolaires (10 500 FCFA) - total boutique 20 500 FCFA", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    // 📄 PDF JOINT (header DOCUMENT) — ⭐ 2026-12-20 : metaName → recu_boutique_pdf
    //    (recréation Meta : édition interdite sur modèle approuvé, 2388124).
    templateKey: "recu_boutique",
    metaName: "recu_boutique_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n\nNous confirmons votre achat à la boutique de {{2}} (Academia Shop).\n\nReçu n° : {{3}}\nDate : {{4}}\nMode de paiement : {{5}}\nÉlève : *{{6}}* ({{7}})\n\nArticles achetés : {{8}}\nTotal payé : *{{9}}* FCFA\n\nLe reçu PDF officiel détaillé est disponible dans votre espace parent Academia Helm.\n\nWhatsApp de l'école : {{10}}\nAppeler l'école : {{11}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "receipt_number", "payment_date", "payment_method", "student_name", "class_name", "shop_items", "shop_total", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "receipt_number", "payment_date", "payment_method", "student_name", "class_name", "shop_items", "shop_total", "school_whatsapp_link", "school_phone_number"],
    headerType: 'DOCUMENT',
    headerDocLabel: "Recu de boutique",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "CSPEBE-SHOP-26-00045", "18/12/2026", "Mobile Money", "Aicha ADANDE", "6ème A", "2 kits scolaires (5 000 FCFA l'unité), 3 manuels scolaires (3 500 FCFA l'unité)", "20 500", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("recu_boutique_v2", 'fr', 'UTILITY', 'DOCUMENT', "Recu de boutique", "Bonjour Mme/M. {{1}},\n\nNous confirmons votre achat à la boutique de {{2}} (Academia Shop).\n\nReçu n° : {{3}}\nDate : {{4}}\nMode de paiement : {{5}}\nÉlève : *{{6}}* ({{7}})\n\nArticles achetés : {{8}}\nTotal payé : *{{9}}* FCFA\n\nLe reçu PDF officiel détaillé est disponible dans votre espace parent Academia Helm.\n\nWhatsApp de l'école : {{10}}\nAppeler l'école : {{11}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "CSPEBE-SHOP-26-00045", "18/12/2026", "Mobile Money", "Aicha ADANDE", "6ème A", "2 kits scolaires (5 000 FCFA l'unité), 3 manuels scolaires (3 500 FCFA l'unité)", "20 500", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "relance_scolarite_1",
    metaName: "relance_scolarite_1_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nNous vous rappelons qu'un solde reste à régler pour les frais scolaires de votre enfant à {{2}}.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nMerci de bien vouloir procéder au règlement dans les meilleurs délais. Pour toute question, contactez l'administration de l'établissement.\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Rappel de paiement",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("relance_scolarite_1_v2", 'fr', 'UTILITY', 'TEXT', "Rappel de paiement", "Bonjour Mme/M. {{1}},\n \nNous vous rappelons qu'un solde reste à régler pour les frais scolaires de votre enfant à {{2}}.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nMerci de bien vouloir procéder au règlement dans les meilleurs délais. Pour toute question, contactez l'administration de l'établissement.\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "relance_scolarite_2",
    metaName: "relance_scolarite_2_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nMalgré notre précédent rappel, le solde des frais scolaires de votre enfant à {{2}} reste impayé.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nNous vous invitons à régulariser cette situation dans les plus brefs délais afin d'éviter toute mesure conservatoire (blocage de l'accès aux résultats).\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Rappel urgent de paiement",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("relance_scolarite_2_v2", 'fr', 'UTILITY', 'TEXT', "Rappel urgent de paiement", "Bonjour Mme/M. {{1}},\n \nMalgré notre précédent rappel, le solde des frais scolaires de votre enfant à {{2}} reste impayé.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nNous vous invitons à régulariser cette situation dans les plus brefs délais afin d'éviter toute mesure conservatoire (blocage de l'accès aux résultats).\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "mise_en_demeure",
    metaName: "mise_en_demeure_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nAprès plusieurs rappels restés sans suite, nous sommes au regret de vous informer qu'une mise en demeure finale est émise par {{2}} pour les frais scolaires de votre enfant.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nSans régularisation sous 8 jours, des mesures administratives seront engagées : suspension des services de l'établissement et blocage de l'accès aux résultats scolaires.\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "student_name", "class_name", "fee_label", "balance_due", "academic_year_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Mise en demeure finale",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("mise_en_demeure_v2", 'fr', 'UTILITY', 'TEXT', "Mise en demeure finale", "Bonjour Mme/M. {{1}},\n \nAprès plusieurs rappels restés sans suite, nous sommes au regret de vous informer qu'une mise en demeure finale est émise par {{2}} pour les frais scolaires de votre enfant.\n \nÉlève : *{{3}}*\nClasse : {{4}}\nFrais concernés : {{5}}\nSolde restant : *{{6}}* FCFA\nAnnée scolaire : {{7}}\n \nSans régularisation sous 8 jours, des mesures administratives seront engagées : suspension des services de l'établissement et blocage de l'accès aux résultats scolaires.\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "Aicha ADANDE", "6ème A", "Frais de scolarité - Décembre", "21 000", "2026-2027", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    // ⭐ 2026-12-20 — NOUVEAU MODÈLE PROMOTEUR (création bulletin_published_pdf :
    //    Meta interdit d'éditer un modèle approuvé — erreur 2388124 verrou 24 h ;
    //    le modèle bulletin_published d'origine (7 vars, sans PDF) reste APPROVED
    //    en repli jusqu'à la bascule complète).
    // 📄 PDF JOINT (header DOCUMENT) : le bulletin visé (directeur + enseignant)
    //    est joint au message + lien de téléchargement {{8}}.
    //    Corps EXACT du promoteur — 10 variables positionnelles :
    //    {{1}} parent · {{2}} élève · {{3}} classe · {{4}} période ·
    //    {{5}} évaluation · {{6}} moyenne · {{7}} rang · {{8}} lien ·
    //    {{9}} WhatsApp école · {{10}} téléphone école (8-10 injectés par le
    //    service central : branding + pdfUrl).
    templateKey: "bulletin_published",
    metaName: "bulletin_published_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n\nNous vous transmettons le bulletin de *{{2}}* ({{3}}) — {{4}} · Évaluation : {{5}}.\n\nMoyenne générale : {{6}}/20\nRang : {{7}}\n\nLe bulletin PDF, visé par le directeur et l'enseignant titulaire, est joint à ce message.\nVous pouvez également le télécharger ici :\n{{8}}\n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "class_name", "period_name", "evaluation_label", "average_score", "rank_label", "bulletin_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "class_name", "period_name", "evaluation_label", "average_score", "rank_label", "bulletin_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'DOCUMENT',
    headerDocLabel: "Bulletin",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Paul ADANDE", "BABA MOUSSA Aziza", "CE1 A", "Trimestre 1", "Évaluation mensuelle 2 – mois de novembre 2026", "14.43", "10e sur 36", "https://downloads.academiahelm.com/bulletins/e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb/02b669da-0c75-4ce6-ab9e-6ed1e83389bd/bulletin-a210cc14-08df-4b47-a0c0-1efd72899b6c-ee4838fb-b018-441b-8fc4-2220f96588a6.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("bulletin_published_v2", 'fr', 'UTILITY', 'DOCUMENT', "Bulletin", "Bonjour Mme/M. {{1}},\n\nNous vous transmettons le bulletin de *{{2}}* ({{3}}) — {{4}} · Évaluation : {{5}}.\n\nMoyenne générale : {{6}}/20\nRang : {{7}}\n\nLe bulletin PDF, visé par le directeur et l'enseignant titulaire, est joint à ce message.\nVous pouvez également le télécharger ici :\n{{8}}\n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction", ["Paul ADANDE", "BABA MOUSSA Aziza", "CE1 A", "Trimestre 1", "Évaluation mensuelle 2 – mois de novembre 2026", "14.43", "10e sur 36", "https://downloads.academiahelm.com/bulletins/e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb/02b669da-0c75-4ce6-ab9e-6ed1e83389bd/bulletin-a210cc14-08df-4b47-a0c0-1efd72899b6c-ee4838fb-b018-441b-8fc4-2220f96588a6.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "absence_created",
    metaName: "absence_created_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nNous vous informons que *{{2}}* a été marqué(e) absent(e) le {{3}} à {{4}}.\n \nJustification : {{5}}\n \nSi l'absence était prévue ou si vous disposez d'un justificatif, merci de contacter l'administration dans les plus brefs délais.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "absence_date", "school_name", "justification", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "absence_date", "school_name", "justification", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Absence enregistrée",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Aicha ADANDE", "07/12/2026", "CSPEB", "Rendez-vous médical", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("absence_created_v2", 'fr', 'UTILITY', 'TEXT', "Absence enregistrée", "Bonjour Mme/M. {{1}},\n \nNous vous informons que *{{2}}* a été marqué(e) absent(e) le {{3}} à {{4}}.\n \nJustification : {{5}}\n \nSi l'absence était prévue ou si vous disposez d'un justificatif, merci de contacter l'administration dans les plus brefs délais.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "Aicha ADANDE", "07/12/2026", "CSPEB", "Rendez-vous médical", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "exam_scheduled",
    metaName: "exam_scheduled_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nUn examen est programmé à {{2}} pour votre enfant.\n \nExamen : *{{3}}*\nType : {{4}}\nDate : *{{5}}*\n \nMerci de vous assurer que votre enfant est bien préparé(e) et présent(e) le jour venu.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "exam_name", "exam_type", "exam_date", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "exam_name", "exam_type", "exam_date", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Examen programmé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "Composition du premier trimestre", "Composition", "15/12/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("exam_scheduled_v2", 'fr', 'UTILITY', 'TEXT', "Examen programmé", "Bonjour Mme/M. {{1}},\n \nUn examen est programmé à {{2}} pour votre enfant.\n \nExamen : *{{3}}*\nType : {{4}}\nDate : *{{5}}*\n \nMerci de vous assurer que votre enfant est bien préparé(e) et présent(e) le jour venu.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "Composition du premier trimestre", "Composition", "15/12/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "facture_abonnement",
    metaName: "facture_abonnement_v3",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour {{1}},\n \nVeuillez trouver ci-après votre facture pour votre abonnement Academia Helm.\n \nFacture n° : *{{2}}*\nDescription : {{3}}\nMontant : *{{4}}* FCFA\nDate d'émission : {{5}}\nÉchéance de paiement : {{6}}\n \nLe règlement peut être effectué en ligne par FedaPay ou en espèces auprès de votre agent Academia Helm. Votre abonnement est activé dès réception du règlement.\n \nPour toute question concernant cette facture, contactez votre agent Academia Helm.",
    bodyVariables: ["etablissement", "invoice_number", "description", "amount", "issue_date", "due_date"],
    variableNames: ["etablissement", "invoice_number", "description", "amount", "issue_date", "due_date"],
    headerType: 'TEXT',
    headerDocLabel: "Facture d'abonnement Academia Helm",
    footerText: STANDARD_FOOTER,
    buttonUrl: '',
    buttonText: '',
    example: ["Collège d'Enseignement Général de Porto-Novo", "AH-SUB-2026-00012", "Abonnement Annuel - Plan Croissance", "180 000", "01/12/2026", "31/12/2026"],
    metaCreationPayload: buildMetaPayload("facture_abonnement_v3", 'fr', 'UTILITY', 'TEXT', "Facture d'abonnement Academia Helm", "Bonjour {{1}},\n \nVeuillez trouver ci-après votre facture pour votre abonnement Academia Helm.\n \nFacture n° : *{{2}}*\nDescription : {{3}}\nMontant : *{{4}}* FCFA\nDate d'émission : {{5}}\nÉchéance de paiement : {{6}}\n \nLe règlement peut être effectué en ligne par FedaPay ou en espèces auprès de votre agent Academia Helm. Votre abonnement est activé dès réception du règlement.\n \nPour toute question concernant cette facture, contactez votre agent Academia Helm.", ["Collège d'Enseignement Général de Porto-Novo", "AH-SUB-2026-00012", "Abonnement Annuel - Plan Croissance", "180 000", "01/12/2026", "31/12/2026"], false),
  },
  {
    // ⭐ MISE À JOUR v2.1 via edit-template (modèle déjà approuvé sous ce nom) — repasse PENDING.
    templateKey: "annonce_ecole",
    metaName: "annonce_ecole_v2",
    language: 'fr',
    category: 'MARKETING',
    creditCost: 6,
    bodyText: "Bonjour Mme/M. {{1}},\n \nUne nouvelle annonce a été publiée par {{2}}.\n \nTitre : *{{3}}*\n \nMessage de l'annonce : {{4}}\n \nPour toute question, contactez l'administration de l'établissement.\n \n\nWhatsApp de l'école : {{5}}\nAppeler l'école : {{6}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "school_name", "announcement_title", "announcement_body", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "school_name", "announcement_title", "announcement_body", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Nouvelle annonce",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "CSPEB", "Réunion de parents du 20 décembre", "La réunion de parents du premier trimestre se tiendra le samedi 20 décembre à 9h dans la cour de l'établissement", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("annonce_ecole_v2", 'fr', 'MARKETING', 'TEXT', "Nouvelle annonce", "Bonjour Mme/M. {{1}},\n \nUne nouvelle annonce a été publiée par {{2}}.\n \nTitre : *{{3}}*\n \nMessage de l'annonce : {{4}}\n \nPour toute question, contactez l'administration de l'établissement.\n \n\nWhatsApp de l'école : {{5}}\nAppeler l'école : {{6}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "CSPEB", "Réunion de parents du 20 décembre", "La réunion de parents du premier trimestre se tiendra le samedi 20 décembre à 9h dans la cour de l'établissement", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "admission_recue",
    metaName: "admission_recue_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nNous accusons réception de la demande d'admission de *{{2}}* pour l'année scolaire {{3}} en classe de {{4}} auprès de l'établissement {{5}}.\n \nNuméro de dossier : {{6}}\n \nNotre équipe pédagogique examinera votre demande dans les meilleurs délais et reviendra vers vous pour les prochaines étapes.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "academic_year", "class_name", "school_name", "file_number", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "academic_year", "class_name", "school_name", "file_number", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Accuse de réception - Admission",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Aicha ADANDE", "2025-2026", "CP1", "CSPEB", "ADM-2025-001", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("admission_recue_v2", 'fr', 'UTILITY', 'TEXT', "Accuse de réception - Admission", "Bonjour Mme/M. {{1}},\n \nNous accusons réception de la demande d'admission de *{{2}}* pour l'année scolaire {{3}} en classe de {{4}} auprès de l'établissement {{5}}.\n \nNuméro de dossier : {{6}}\n \nNotre équipe pédagogique examinera votre demande dans les meilleurs délais et reviendra vers vous pour les prochaines étapes.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "Aicha ADANDE", "2025-2026", "CP1", "CSPEB", "ADM-2025-001", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "inscription_confirmee",
    metaName: "inscription_confirmee_v3",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nFélicitations ! L'inscription de *{{2}}* est officiellement confirmée à l'établissement {{3}}.\n \nClasse : {{4}}\nMatricule : {{5}}\nAnnée scolaire : {{6}}\n \nConservez précieusement ce matricule : il vous sera demande pour toute communication avec l'école.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "school_name", "class_name", "student_id", "academic_year", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "school_name", "class_name", "student_id", "academic_year", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Inscription confirmée",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "CP1", "001", "2025-2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("inscription_confirmee_v3", 'fr', 'UTILITY', 'TEXT', "Inscription confirmée", "Bonjour Mme/M. {{1}},\n \nFélicitations ! L'inscription de *{{2}}* est officiellement confirmée à l'établissement {{3}}.\n \nClasse : {{4}}\nMatricule : {{5}}\nAnnée scolaire : {{6}}\n \nConservez précieusement ce matricule : il vous sera demande pour toute communication avec l'école.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "CP1", "001", "2025-2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "candidature_recue",
    metaName: "candidature_recue_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nNous avons bien reçu votre candidature pour le poste de {{2}} auprès de l'établissement {{3}}.\n \nVotre profil sera examiné par notre équipe de recrutement. Si votre candidature est retenue, vous serez contacté(e) pour la suite du processus.\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "job_title", "school_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "job_title", "school_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Candidature reçue",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("candidature_recue_v2", 'fr', 'UTILITY', 'TEXT', "Candidature reçue", "Bonjour Mme/M. *{{1}}*,\n \nNous avons bien reçu votre candidature pour le poste de {{2}} auprès de l'établissement {{3}}.\n \nVotre profil sera examiné par notre équipe de recrutement. Si votre candidature est retenue, vous serez contacté(e) pour la suite du processus.\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "entretien_programme",
    metaName: "entretien_programme_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nUn entretien est programmé pour votre candidature au poste de {{2}} chez {{3}}.\n \nDate : {{4}}\nHeure : {{5}}\nFormat : {{6}}\nÉvaluateur : {{7}}\n \nLien / Contact : {{8}}\n \nMerci de confirmer votre présence.\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "job_title", "school_name", "interview_date", "interview_time", "interview_format", "interviewer_name", "contact_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "job_title", "school_name", "interview_date", "interview_time", "interview_format", "interviewer_name", "contact_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Entretien programmé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "15/01/2026", "10h00", "Visioconférence", "M. Kossi ADANDE", "https://meet.google.com/abc-defg-hij", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("entretien_programme_v2", 'fr', 'UTILITY', 'TEXT', "Entretien programmé", "Bonjour Mme/M. *{{1}}*,\n \nUn entretien est programmé pour votre candidature au poste de {{2}} chez {{3}}.\n \nDate : {{4}}\nHeure : {{5}}\nFormat : {{6}}\nÉvaluateur : {{7}}\n \nLien / Contact : {{8}}\n \nMerci de confirmer votre présence.\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "15/01/2026", "10h00", "Visioconférence", "M. Kossi ADANDE", "https://meet.google.com/abc-defg-hij", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "test_programme",
    metaName: "test_programme_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nUn test est programmé pour votre candidature au poste de {{2}} chez {{3}}.\n \nTest : {{4}}\nDurée : {{5}}\nBarème : {{6}} / Seuil de réussite : {{7}}\n \nInstructions : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "job_title", "school_name", "test_name", "test_duration", "test_max_score", "test_pass_score", "test_instructions", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "job_title", "school_name", "test_name", "test_duration", "test_max_score", "test_pass_score", "test_instructions", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Test programmé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "Test de compétences pédagogiques", "60 minutes", "100", "50", "Aucun document autorisé", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("test_programme_v2", 'fr', 'UTILITY', 'TEXT', "Test programmé", "Bonjour Mme/M. *{{1}}*,\n \nUn test est programmé pour votre candidature au poste de {{2}} chez {{3}}.\n \nTest : {{4}}\nDurée : {{5}}\nBarème : {{6}} / Seuil de réussite : {{7}}\n \nInstructions : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "Test de compétences pédagogiques", "60 minutes", "100", "50", "Aucun document autorisé", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "resultat_entretien",
    metaName: "resultat_entretien_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nSuite à votre entretien pour le poste de {{2}} chez {{3}}, nous vous informons que votre candidature est {{4}}.\n \nRetour de l'évaluateur : {{5}}\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "job_title", "school_name", "application_status", "interviewer_feedback", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "job_title", "school_name", "application_status", "interviewer_feedback", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Résultat entretien",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "retenue", "Très bonne présentation, profil adapté au poste", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("resultat_entretien_v2", 'fr', 'UTILITY', 'TEXT', "Résultat entretien", "Bonjour Mme/M. *{{1}}*,\n \nSuite à votre entretien pour le poste de {{2}} chez {{3}}, nous vous informons que votre candidature est {{4}}.\n \nRetour de l'évaluateur : {{5}}\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "retenue", "Très bonne présentation, profil adapté au poste", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "resultat_test",
    metaName: "resultat_test_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nSuite au test \"{{2}}\" pour votre candidature au poste de {{3}} chez {{4}}, votre résultat est {{5}}.\n \nScore : {{6}} / {{7}}\n \nRetour : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "test_name", "job_title", "school_name", "test_result", "test_score", "test_max_score", "test_feedback", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "test_name", "job_title", "school_name", "test_result", "test_score", "test_max_score", "test_feedback", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Résultat test",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Test de compétences pédagogiques", "Professeur de Mathématiques", "CSPEB", "réussi", "78", "100", "Très bonnes réponses sur la didactique", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("resultat_test_v2", 'fr', 'UTILITY', 'TEXT', "Résultat test", "Bonjour Mme/M. *{{1}}*,\n \nSuite au test \"{{2}}\" pour votre candidature au poste de {{3}} chez {{4}}, votre résultat est {{5}}.\n \nScore : {{6}} / {{7}}\n \nRetour : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Test de compétences pédagogiques", "Professeur de Mathématiques", "CSPEB", "réussi", "78", "100", "Très bonnes réponses sur la didactique", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "embauche_confirmee",
    metaName: "embauche_confirmee_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nFélicitations ! Vous êtes officiellement embauché(e) chez {{2}} pour le poste de {{3}}.\n \nType de contrat : {{4}}\nDate de prise de fonction : {{5}}\nSalaire : {{6}}\n \nVotre contrat : {{7}}\n \nBienvenue dans l'équipe !\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["candidate_name", "school_name", "job_title", "contract_type", "start_date", "salary_amount", "contract_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "school_name", "job_title", "contract_type", "start_date", "salary_amount", "contract_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Embauche confirmée",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "CDI", "01/09/2026", "350000 FCFA", "https://academiahelm.com/contract/abc123", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("embauche_confirmee_v2", 'fr', 'UTILITY', 'TEXT', "Embauche confirmée", "Bonjour Mme/M. *{{1}}*,\n \nFélicitations ! Vous êtes officiellement embauché(e) chez {{2}} pour le poste de {{3}}.\n \nType de contrat : {{4}}\nDate de prise de fonction : {{5}}\nSalaire : {{6}}\n \nVotre contrat : {{7}}\n \nBienvenue dans l'équipe !\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction", ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "CDI", "01/09/2026", "350000 FCFA", "https://academiahelm.com/contract/abc123", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "contrat_signe",
    metaName: "contrat_signe_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre contrat de travail chez {{2}} (poste : {{3}}) a été signé avec succès.\n \nType de contrat : {{4}}\nDate de signature : {{5}}\n \nTélécharger : {{6}}\n \nBienvenue définitivement dans l'équipe !\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["employee_name", "school_name", "job_title", "contract_type", "signature_date", "contract_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["employee_name", "school_name", "job_title", "contract_type", "signature_date", "contract_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Contrat signé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "CDI", "15/01/2026", "https://academiahelm.com/contract/abc123.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("contrat_signe_v2", 'fr', 'UTILITY', 'TEXT', "Contrat signé", "Bonjour Mme/M. {{1}},\n \nVotre contrat de travail chez {{2}} (poste : {{3}}) a été signé avec succès.\n \nType de contrat : {{4}}\nDate de signature : {{5}}\n \nTélécharger : {{6}}\n \nBienvenue définitivement dans l'équipe !\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction", ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "CDI", "15/01/2026", "https://academiahelm.com/contract/abc123.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "candidature_rejetee",
    metaName: "candidature_rejetee_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nNous vous remercions de l'intérêt que vous portez à {{2}} pour le poste de {{3}}.\n \nAprès examen de votre candidature, nous regrettons de vous informer que nous ne pourrons pas donner une suite favorable à votre demande.\n \nMotif : {{4}}\n \nNous vous souhaitons plein de succès dans vos futures démarches.\n \n\nWhatsApp de l'école : {{5}}\nAppeler l'école : {{6}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "school_name", "job_title", "rejection_message", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "school_name", "job_title", "rejection_message", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Suite candidature",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "Nous vous remercions de votre compréhension", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("candidature_rejetee_v2", 'fr', 'UTILITY', 'TEXT', "Suite candidature", "Bonjour Mme/M. *{{1}}*,\n \nNous vous remercions de l'intérêt que vous portez à {{2}} pour le poste de {{3}}.\n \nAprès examen de votre candidature, nous regrettons de vous informer que nous ne pourrons pas donner une suite favorable à votre demande.\n \nMotif : {{4}}\n \nNous vous souhaitons plein de succès dans vos futures démarches.\n \n\nWhatsApp de l'école : {{5}}\nAppeler l'école : {{6}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "CSPEB", "Professeur de Mathématiques", "Nous vous remercions de votre compréhension", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "demande_documents",
    metaName: "demande_documents_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nPour finaliser votre dossier de candidature (poste : {{2}}) chez {{3}}, merci de fournir les documents suivants via le lien sécurisé ci-dessous :\n \nDocuments requis : {{4}}\n \nLien de televersement : {{5}}\nDate limite : {{6}}\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "job_title", "school_name", "required_documents", "upload_link", "deadline_date", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "job_title", "school_name", "required_documents", "upload_link", "deadline_date", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Documents à fournir",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "CV, Diplome, Casier judiciaire", "https://academiahelm.com/upload/token123", "22/01/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("demande_documents_v2", 'fr', 'UTILITY', 'TEXT', "Documents à fournir", "Bonjour Mme/M. *{{1}}*,\n \nPour finaliser votre dossier de candidature (poste : {{2}}) chez {{3}}, merci de fournir les documents suivants via le lien sécurisé ci-dessous :\n \nDocuments requis : {{4}}\n \nLien de televersement : {{5}}\nDate limite : {{6}}\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Professeur de Mathématiques", "CSPEB", "CV, Diplome, Casier judiciaire", "https://academiahelm.com/upload/token123", "22/01/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "identifiants_connexion",
    metaName: "notification_portail_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre compte a été créé sur la plateforme de {{2}}.\n \nPour vous connecter : {{3}}\n \nVos accès personnels vous ont été communiqués par email.\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nL'administration",
    bodyVariables: ["user_name", "school_name", "portal_url", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["user_name", "school_name", "portal_url", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Compte cree sur la plateforme",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "CSPEB", "https://cspeb.academiahelm.com/login", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("notification_portail_v2", 'fr', 'UTILITY', 'TEXT', "Compte cree sur la plateforme", "Bonjour Mme/M. {{1}},\n \nVotre compte a été créé sur la plateforme de {{2}}.\n \nPour vous connecter : {{3}}\n \nVos accès personnels vous ont été communiqués par email.\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nL'administration", ["Erhel DEGBE", "CSPEB", "https://cspeb.academiahelm.com/login", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    // ⭐ 2026-12-22 (demande promoteur) — COMPTE PARENT : bienvenue + étapes
    //    via WhatsApp API, envoyé par ParentAccountNotificationService
    //    (module Élèves → Famille → « Création de compte », création multiple
    //    ET envoi groupé).
    //
    //    ⚠ CONFORMITÉ META : Meta REFUSE tout modèle contenant des
    //    identifiants/mots de passe en clair — 6 rejets automatiques <15 s
    //    prouvés le 22/12 (identifiants_parent_v2..v6 + le v4 sans
    //    « Mot de passe » explicite ; et historiquement
    //    compte_parent_identifiants / acces_compte_parent /
    //    notification_portail_v2 [RH]). Le A/B v7 (PENDING sans les
    //    identifiants) a isolé la cause : le duo « Identifiant/Mot de passe »
    //    dans le corps.
    //
    //    ⇒ FLUX EN 2 TEMPS conforme :
    //       1. CE modèle (bienvenue) : annonce + ÉTAPES (lien
    //          https://academiahelm.com/downloads — pages APPROVED portent
    //          toutes leurs URLs EN DUR ; une URL complète passée EN VARIABLE
    //          est rejetée instantanément, testé le 22/12) + bouton rapide
    //          « Recevoir mes identifiants » ;
    //       2. le parent clique → fenêtre de service 24 h OUVERTE → le
    //          webhook (WhatsappCloudWebhookController
    //          .sendParentCredentialsOnDemand) répond en message LIBRE avec
    //          identifiant + mot de passe régénéré (consentement explicite).
    //    L'email du même envoi continue de porter les identifiants complets.
    //
    //    Bloc contact secrétariat résolu dynamiquement ({{4}}/{{5}} — module
    //    « students » dans CONTACT_AWARE_MODULES). school_name = nom RÉEL de
    //    la base, injecté auto (identique à l'affichage mobile).
    templateKey: "compte_parent_identifiants",
    metaName: "compte_parent_bienvenue_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nLe compte parent de votre enfant *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter sur l'application mobile :\n• Téléchargez l'application Academia Helm : https://academiahelm.com/downloads\n• Ouvrez l'application, puis appuyez sur le bouton jaune « Sélectionner mon école »\n• Sur la page « Sélectionner votre école », sélectionnez votre école dans la liste\n• Sur la page « Accéder à votre portail », sélectionnez le profil Parent/Élève\n• Sur la page de connexion, saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLe secrétariat",
    bodyVariables: ["parent_name", "eleve", "school_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "eleve", "school_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Compte parent créé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Fatou ADANDE", "CSP Mon Avenir Plus NDali", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    // Payload de création : boutons mixtes URL + QUICK_REPLY (buildMetaPayload
    // standard ne gère que le bouton URL unique → payload écrit à la main).
    metaCreationPayload: {
      name: "compte_parent_bienvenue_v2",
      language: 'fr',
      category: 'UTILITY',
      components: [
        { type: 'HEADER', format: 'TEXT', text: "Compte parent créé" },
        {
          type: 'BODY',
          text: "Bonjour Mme/M. *{{1}}*,\n \nLe compte parent de votre enfant *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter sur l'application mobile :\n• Téléchargez l'application Academia Helm : https://academiahelm.com/downloads\n• Ouvrez l'application, puis appuyez sur le bouton jaune « Sélectionner mon école »\n• Sur la page « Sélectionner votre école », sélectionnez votre école dans la liste\n• Sur la page « Accéder à votre portail », sélectionnez le profil Parent/Élève\n• Sur la page de connexion, saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLe secrétariat",
          example: { body_text: [["ADANDE Paul", "Fatou ADANDE", "CSP Mon Avenir Plus NDali", "https://wa.me/2290195280086", "+229 01 95 28 00 86"]] },
        },
        { type: 'FOOTER', text: STANDARD_FOOTER },
        {
          type: 'BUTTONS',
          buttons: [
            { type: 'URL', text: 'Consulter le site', url: 'https://app.academiahelm.com/s/{{1}}', example: ['cspeb'] },
            { type: 'QUICK_REPLY', text: 'Recevoir mes identifiants' },
          ],
        },
      ],
    },
  },
  {
    // ⭐ 2026-12-22 (retour promoteur) — VERSION v3 du bienvenue compte parent :
    //    le lien de téléchargement n'est PLUS écrit en dur dans le corps — le
    //    corps annonce les étapes et le BOUTON « Télécharger l'application »
    //    pointe vers https://academiahelm.com/dl (URL FIXE, Meta-valide) qui
    //    redirige à l'EXÉCUTION vers le lien Play Store du promoteur
    //    (PLAY_STORE_URL / NEXT_PUBLIC_PLAY_STORE_URL lu côté serveur web,
    //    modifiable dans les variables d'environnement SANS resoumission Meta
    //    ni rebuild — fallback : le lien Play Store OFFICIEL de l'app
    //    com.yehiortech.academiahelm, JAMAIS la page /downloads).
    //
    //    ⚠ Rappel conformité Meta (prouvé le 22/12) : une URL complète passée
    //    EN VARIABLE du corps est rejetée instantanément → le lien passe par
    //    le bouton URL (domaine fixe academiahelm.com, déjà présent dans les
    //    corps approuvés) ; le fichier de redirection /dl change la cible.
    //
    //    ⚠ DÉPLOIEMENT : la route /dl doit être EN LIGNE avant la soumission
    //    (Meta teste l'URL du bouton à la création). Soumission : POST
    //    /settings/whatsapp/create-template avec le metaCreationPayload
    //    ci-dessous, ou scripts/register-whatsapp-cloud-templates.mjs --submit.
    //    L'ENVOI bascule automatiquement vers cette v3 dès qu'elle est
    //    APPROVED (ParentAccountNotificationService), sinon repli v2.
    templateKey: "compte_parent_identifiants_v3",
    metaName: "compte_parent_bienvenue_v3",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nLe compte parent de votre enfant *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter sur l'application mobile :\n• Téléchargez l'application Academia Helm avec le bouton « Télécharger l'application » ci-dessous\n• Ouvrez l'application, puis appuyez sur le bouton jaune « Sélectionner mon école »\n• Sur la page « Sélectionner votre école », sélectionnez votre école dans la liste\n• Sur la page « Accéder à votre portail », sélectionnez le profil Parent/Élève\n• Sur la page de connexion, saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLe secrétariat",
    bodyVariables: ["parent_name", "eleve", "school_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "eleve", "school_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Compte parent créé",
    footerText: STANDARD_FOOTER,
    // ⭐ URL FIXE (aucune variable) — la cible réelle est pilotée par la
    //    redirection /dl (web) : PLAY_STORE_URL lu à l'exécution.
    buttonUrl: "https://academiahelm.com/dl",
    buttonText: "Télécharger l'application",
    example: ["ADANDE Paul", "Fatou ADANDE", "CSP Mon Avenir Plus NDali", "https://wa.me/2290194172725", "+229 01 94 17 27 25"],
    metaCreationPayload: {
      name: "compte_parent_bienvenue_v3",
      language: 'fr',
      category: 'UTILITY',
      components: [
        { type: 'HEADER', format: 'TEXT', text: "Compte parent créé" },
        {
          type: 'BODY',
          text: "Bonjour Mme/M. *{{1}}*,\n \nLe compte parent de votre enfant *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter sur l'application mobile :\n• Téléchargez l'application Academia Helm avec le bouton « Télécharger l'application » ci-dessous\n• Ouvrez l'application, puis appuyez sur le bouton jaune « Sélectionner mon école »\n• Sur la page « Sélectionner votre école », sélectionnez votre école dans la liste\n• Sur la page « Accéder à votre portail », sélectionnez le profil Parent/Élève\n• Sur la page de connexion, saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLe secrétariat",
          example: { body_text: [["ADANDE Paul", "Fatou ADANDE", "CSP Mon Avenir Plus NDali", "https://wa.me/2290194172725", "+229 01 94 17 27 25"]] },
        },
        { type: 'FOOTER', text: STANDARD_FOOTER },
        {
          type: 'BUTTONS',
          buttons: [
            { type: 'URL', text: "Télécharger l'application", url: 'https://academiahelm.com/dl' },
            { type: 'QUICK_REPLY', text: 'Recevoir mes identifiants' },
          ],
        },
      ],
    },
  },
  {
    // ⭐ 2026-12-24 (demande promoteur) — IDENTIFIANTS DU PERSONNEL PAR WHATSAPP
    //    (module RH > Administration : bouton unitaire + envoi groupé, miroir
    //    exact du flux compte_parent_bienvenue_v2/v3 du module Élèves).
    //
    //    ⚠ CONFORMITÉ META (prouvé le 22/12 — 6 rejets automatiques <15 s) :
    //    Meta REFUSE tout modèle contenant des identifiants/mots de passe en
    //    clair. Le corps annonce donc SEULEMENT la création du compte + les
    //    étapes de connexion + le bouton rapide « Recevoir mes identifiants » :
    //    le personnel clique → fenêtre de service 24 h ouverte → le webhook
    //    (WhatsappCloudWebhookController.sendStaffCredentialsOnDemand) répond
    //    en message LIBRE avec identifiant (matricule enseignant ou email) +
    //    mot de passe RÉGÉNÉRÉ (consentement explicite du titulaire du numéro).
    //    L'email du même envoi porte toujours les identifiants complets
    //    (StaffCredentialService.sendCredentialsByWhatsApp).
    //
    //    ⚠ 24/12 — SOUMISSION RÉELLE : v1 REJETÉE INSTANTANÉMENT par Meta
    //    (INCORRECT_CATEGORY) à cause de la balle « appuyez sur le bouton
    //    « Recevoir mes identifiants » … ils vous seront envoyés ici même » :
    //    la PROMESSE d'envoi d'identifiants dans le corps est reclassée
    //    AUTHENTICATION (même filtre que identifiants_connexion_v3). Corps
    //    réeligné sur le parent APPROUVÉ compte_parent_bienvenue_v3 :
    //    « identifiants » cité UNE seule fois, aucune promesse d'envoi — le
    //    bouton QUICK_REPLY reste en place (envoi à la demande via webhook).
    //    Recréation même nom bloquée par Meta 2388023 (nom réservé ~24 h après
    //    suppression) → nom v2 SOUMIS et metaName BASCULÉ (procédure _v2 du
    //    dépôt). Payload soumis depuis le sandbox via le compte propriétaire
    //    CSP (PARAMETRES:write) : scripts/submit_staff_whatsapp_template_v2.py.
    //
    //    Variables POSITIONNELLES {{1}}..{{N}} (snake_case rejeté par Meta).
    //    Bloc contact école injecté automatiquement (module « hr » dans
    //    CONTACT_AWARE_MODULES). school_name = nom RÉEL de la base.
    templateKey: "compte_personnel_identifiants",
    metaName: "compte_personnel_bienvenue_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nVotre compte *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter à la plateforme :\n• Ouvrez l'application mobile Academia Helm ou le site web de l'école (bouton « Consulter le site » ci-dessous)\n• Sur la page de connexion, sélectionnez votre profil puis saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["staff_name", "role_label", "school_name", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["staff_name", "role_label", "school_name", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Compte créé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Enseignant", "CSP Mon Avenir Plus NDali", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    // Payload de création : boutons mixtes URL + QUICK_REPLY (miroir exact du
    // payload approuvé compte_parent_bienvenue_v2 — buildMetaPayload standard
    // ne gère que le bouton URL unique → payload écrit à la main).
    metaCreationPayload: {
      name: "compte_personnel_bienvenue_v2",
      language: 'fr',
      category: 'UTILITY',
      components: [
        { type: 'HEADER', format: 'TEXT', text: "Compte créé" },
        {
          type: 'BODY',
          text: "Bonjour Mme/M. *{{1}}*,\n \nVotre compte *{{2}}* a été créé chez *{{3}}*.\n \nPour vous connecter à la plateforme :\n• Ouvrez l'application mobile Academia Helm ou le site web de l'école (bouton « Consulter le site » ci-dessous)\n• Sur la page de connexion, sélectionnez votre profil puis saisissez vos identifiants\n \nPour toute question, contactez le secrétariat de l'école :\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLa Direction",
          example: { body_text: [["ADANDE Paul", "Enseignant", "CSP Mon Avenir Plus NDali", "https://wa.me/2290195280086", "+229 01 95 28 00 86"]] },
        },
        { type: 'FOOTER', text: STANDARD_FOOTER },
        {
          type: 'BUTTONS',
          buttons: [
            { type: 'URL', text: 'Consulter le site', url: 'https://app.academiahelm.com/s/{{1}}', example: ['cspeb'] },
            { type: 'QUICK_REPLY', text: 'Recevoir mes identifiants' },
          ],
        },
      ],
    },
  },
  {
    templateKey: "decision_conge",
    metaName: "decision_conge_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre demande de congé ({{2}}) du {{3}} au {{4}} ({{5}} jours) a été {{6}} chez {{7}}.\n \nCommentaire : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["employee_name", "leave_type", "start_date", "end_date", "leave_days", "leave_status", "school_name", "leave_comment", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["employee_name", "leave_type", "start_date", "end_date", "leave_days", "leave_status", "school_name", "leave_comment", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Décision congé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Congé annuel", "01/02/2026", "07/02/2026", "7", "approuvée", "CSPEB", "Bon retour parmi nous", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("decision_conge_v2", 'fr', 'UTILITY', 'TEXT', "Décision congé", "Bonjour Mme/M. {{1}},\n \nVotre demande de congé ({{2}}) du {{3}} au {{4}} ({{5}} jours) a été {{6}} chez {{7}}.\n \nCommentaire : {{8}}\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction", ["Erhel DEGBE", "Congé annuel", "01/02/2026", "07/02/2026", "7", "approuvée", "CSPEB", "Bon retour parmi nous", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "decision_heures_sup",
    metaName: "decision_heures_sup_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVos heures supplémentaires du {{2}} ({{3}}h) ont été {{4}} chez {{5}}.\n \nCommentaire : {{6}}\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["employee_name", "overtime_date", "overtime_hours", "overtime_status", "school_name", "overtime_comment", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["employee_name", "overtime_date", "overtime_hours", "overtime_status", "school_name", "overtime_comment", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Heures supplémentaires",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "15/01/2026", "4", "validées", "CSPEB", "Ces heures seront intégrées à votre prochaine paie", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("decision_heures_sup_v2", 'fr', 'UTILITY', 'TEXT', "Heures supplémentaires", "Bonjour Mme/M. {{1}},\n \nVos heures supplémentaires du {{2}} ({{3}}h) ont été {{4}} chez {{5}}.\n \nCommentaire : {{6}}\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction", ["Erhel DEGBE", "15/01/2026", "4", "validées", "CSPEB", "Ces heures seront intégrées à votre prochaine paie", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "resume_recrutement_quotidien",
    metaName: "resume_recrutement_quotidien_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour,\n \nRésumé recrutement du {{1}} - {{2}} :\n \nNouvelles candidatures : {{3}}\nEntretiens programmés : {{4}}\nEntretiens réalisés : {{5}}\nTests programmés : {{6}}\nTests réalisés : {{7}}\nEmbauches : {{8}}\nRejets : {{9}}\n \nConnectez-vous à votre espace pour le détail.\n \n\nWhatsApp de l'école : {{10}}\nAppeler l'école : {{11}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["summary_date", "school_name", "new_applications", "scheduled_interviews", "completed_interviews", "scheduled_tests", "completed_tests", "hires_count", "rejections_count", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["summary_date", "school_name", "new_applications", "scheduled_interviews", "completed_interviews", "scheduled_tests", "completed_tests", "hires_count", "rejections_count", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Récap recrutement",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["15/01/2026", "CSPEB", "3", "2", "1", "1", "0", "1", "1", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("resume_recrutement_quotidien_v2", 'fr', 'UTILITY', 'TEXT', "Récap recrutement", "Bonjour,\n \nRésumé recrutement du {{1}} - {{2}} :\n \nNouvelles candidatures : {{3}}\nEntretiens programmés : {{4}}\nEntretiens réalisés : {{5}}\nTests programmés : {{6}}\nTests réalisés : {{7}}\nEmbauches : {{8}}\nRejets : {{9}}\n \nConnectez-vous à votre espace pour le détail.\n \n\nWhatsApp de l'école : {{10}}\nAppeler l'école : {{11}}\n\nCordialement,\nL'équipe RH", ["15/01/2026", "CSPEB", "3", "2", "1", "1", "0", "1", "1", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "test_a_passer",
    metaName: "test_a_passer_v2",
    language: 'fr',
    category: 'MARKETING',
    creditCost: 6,
    bodyText: "Bonjour Mme/M. *{{1}}*,\n \nVous êtes invité(e) à passer le test \"{{2}}\" chez {{3}}.\n \nDurée : {{4}} minutes\nÀ passer avant : {{5}}\n \nLien du test : {{6}}\n \nBon courage !\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nL'équipe RH",
    bodyVariables: ["candidate_name", "test_name", "school_name", "test_duration", "deadline_date", "test_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["candidate_name", "test_name", "school_name", "test_duration", "deadline_date", "test_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Test à passer",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Test de compétences pédagogiques", "CSPEB", "60", "22/01/2026 23h59", "https://academiahelm.com/test/token123", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("test_a_passer_v2", 'fr', 'MARKETING', 'TEXT', "Test à passer", "Bonjour Mme/M. *{{1}}*,\n \nVous êtes invité(e) à passer le test \"{{2}}\" chez {{3}}.\n \nDurée : {{4}} minutes\nÀ passer avant : {{5}}\n \nLien du test : {{6}}\n \nBon courage !\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nL'équipe RH", ["Erhel DEGBE", "Test de compétences pédagogiques", "CSPEB", "60", "22/01/2026 23h59", "https://academiahelm.com/test/token123", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "carte_professionnelle",
    metaName: "carte_professionnelle_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre carte professionnelle de {{2}} est disponible.\n \nVous pouvez la télécharger et la présenter à votre employeur ou partenaires.\n \nLien : {{3}}\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["employee_name", "school_name", "card_link", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["employee_name", "school_name", "card_link", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Carte professionnelle",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "CSPEB", "https://academiahelm.com/card/MAT001.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("carte_professionnelle_v2", 'fr', 'UTILITY', 'TEXT', "Carte professionnelle", "Bonjour Mme/M. {{1}},\n \nVotre carte professionnelle de {{2}} est disponible.\n \nVous pouvez la télécharger et la présenter à votre employeur ou partenaires.\n \nLien : {{3}}\n \n\nWhatsApp de l'école : {{4}}\nAppeler l'école : {{5}}\n\nCordialement,\nLa Direction", ["Erhel DEGBE", "CSPEB", "https://academiahelm.com/card/MAT001.pdf", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "soumission_document_pedago",
    metaName: "soumission_document_pedago_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour,\n \nUne nouvelle soumission pédagogique a été effectuée chez {{1}} :\n \nType : {{2}}\nTitre : {{3}}\nEnseignant : {{4}}\nDétails : {{5}}\n \nConnectez-vous à votre espace pour valider.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction pédagogique",
    bodyVariables: ["school_name", "document_type", "document_title", "teacher_name", "document_metadata", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["school_name", "document_type", "document_title", "teacher_name", "document_metadata", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Soumission pédagogique",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["CSPEB", "Fiche pédagogique", "Semaine 3 - Janvier 2026", "Erhel DEGBE", "Classe : CP1 | Matière : Mathématiques", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("soumission_document_pedago_v2", 'fr', 'UTILITY', 'TEXT', "Soumission pédagogique", "Bonjour,\n \nUne nouvelle soumission pédagogique a été effectuée chez {{1}} :\n \nType : {{2}}\nTitre : {{3}}\nEnseignant : {{4}}\nDétails : {{5}}\n \nConnectez-vous à votre espace pour valider.\n \n\nWhatsApp de l'école : {{6}}\nAppeler l'école : {{7}}\n\nCordialement,\nLa Direction pédagogique", ["CSPEB", "Fiche pédagogique", "Semaine 3 - Janvier 2026", "Erhel DEGBE", "Classe : CP1 | Matière : Mathématiques", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "validation_document_pedago",
    metaName: "validation_document_pedago_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre document pédagogique \"{{2}}\" ({{3}}) a été {{4}} chez {{5}}.\n \nRetour : {{6}}\n \nConnectez-vous pour consulter les détails.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction pédagogique",
    bodyVariables: ["teacher_name", "document_title", "document_type", "validation_status", "school_name", "validation_feedback", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["teacher_name", "document_title", "document_type", "validation_status", "school_name", "validation_feedback", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Document validé",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "Semaine 3 - Janvier 2026", "Fiche pédagogique", "validé", "CSPEB", "Très bon travail, contenus conformes au programme officiel", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("validation_document_pedago_v2", 'fr', 'UTILITY', 'TEXT', "Document validé", "Bonjour Mme/M. {{1}},\n \nVotre document pédagogique \"{{2}}\" ({{3}}) a été {{4}} chez {{5}}.\n \nRetour : {{6}}\n \nConnectez-vous pour consulter les détails.\n \n\nWhatsApp de l'école : {{7}}\nAppeler l'école : {{8}}\n\nCordialement,\nLa Direction pédagogique", ["Erhel DEGBE", "Semaine 3 - Janvier 2026", "Fiche pédagogique", "validé", "CSPEB", "Très bon travail, contenus conformes au programme officiel", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    // ⭐ 2026-12-20 : metaName → recapitulatif_pedagogique_pdf + header DOCUMENT
    //    (recréation Meta : édition interdite sur modèle approuvé, 2388124 —
    //    APPROVED le 20/12 sur WABA 2379627572877752, corps inchangé ; le
    //    document REMPLACE l'en-tête texte « Récapitulatif pédagogique »).
    templateKey: "recapitulatif_pedagogique",
    metaName: "recapitulatif_pedagogique_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nVotre récapitulatif pédagogique ({{2}}) est disponible chez {{3}}.\n \nMatricule : {{4}}\nNiveau : {{5}}\nHeures assignées : {{6}} / {{7}} ({{8}})\n \nLe récapitulatif complet vous a été envoyé par email (avec PDF en pièce jointe).\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction pédagogique",
    bodyVariables: ["teacher_name", "academic_year", "school_name", "teacher_id", "teaching_level", "assigned_hours", "required_hours", "workload_status", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["teacher_name", "academic_year", "school_name", "teacher_id", "teaching_level", "assigned_hours", "required_hours", "workload_status", "school_whatsapp_link", "school_phone_number"],
    headerType: 'DOCUMENT',
    headerDocLabel: "Récapitulatif pédagogique",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["Erhel DEGBE", "2025-2026", "CSPEB", "MAT001", "Primaire", "18", "24", "Sous-charge", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("recapitulatif_pedagogique_v2", 'fr', 'UTILITY', 'DOCUMENT', "Récapitulatif pédagogique", "Bonjour Mme/M. {{1}},\n \nVotre récapitulatif pédagogique ({{2}}) est disponible chez {{3}}.\n \nMatricule : {{4}}\nNiveau : {{5}}\nHeures assignées : {{6}} / {{7}} ({{8}})\n \nLe récapitulatif complet vous a été envoyé par email (avec PDF en pièce jointe).\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction pédagogique", ["Erhel DEGBE", "2025-2026", "CSPEB", "MAT001", "Primaire", "18", "24", "Sous-charge", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "sanction_created",
    metaName: "sanction_created_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nNous vous informons qu'une sanction a été notifiée à *{{2}}* au sein de {{3}}.\n \nFaute : {{4}}\nHeures de retenue : {{5}}\nPoints déduits : {{6}}\nConduite restante : {{7}}/20\nDate : {{8}}\n \nPour toute information complémentaire, veuillez contacter l'établissement.\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "school_name", "fault_name", "hours_attributed", "points_deducted", "conduct_remaining", "sanction_date", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "school_name", "fault_name", "hours_attributed", "points_deducted", "conduct_remaining", "sanction_date", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Notification de sanction",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "Retard repeté", "3", "2", "18", "05/08/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("sanction_created_v2", 'fr', 'UTILITY', 'TEXT', "Notification de sanction", "Bonjour Mme/M. {{1}},\n \nNous vous informons qu'une sanction a été notifiée à *{{2}}* au sein de {{3}}.\n \nFaute : {{4}}\nHeures de retenue : {{5}}\nPoints déduits : {{6}}\nConduite restante : {{7}}/20\nDate : {{8}}\n \nPour toute information complémentaire, veuillez contacter l'établissement.\n \n\nWhatsApp de l'école : {{9}}\nAppeler l'école : {{10}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "Retard repeté", "3", "2", "18", "05/08/2026", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
  {
    templateKey: "sanction_cancelled",
    metaName: "sanction_cancelled_v2",
    language: 'fr',
    category: 'UTILITY',
    creditCost: 1,
    bodyText: "Bonjour Mme/M. {{1}},\n \nNous vous informons que la sanction notifiée à *{{2}}* au sein de {{3}} a été annulée.\n \nFaute initiale : {{4}}\nPoints restitués : {{5}}\nNouvelle conduite : {{6}}/20\nMotif d'annulation : {{7}}\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction",
    bodyVariables: ["parent_name", "student_name", "school_name", "fault_name", "points_refunded", "new_conduct", "cancellation_reason", "school_whatsapp_link", "school_phone_number"],
    variableNames: ["parent_name", "student_name", "school_name", "fault_name", "points_refunded", "new_conduct", "cancellation_reason", "school_whatsapp_link", "school_phone_number"],
    headerType: 'TEXT',
    headerDocLabel: "Sanction annulée",
    footerText: STANDARD_FOOTER,
    buttonUrl: "https://app.academiahelm.com/s/{{1}}",
    buttonText: "Consulter le site",
    example: ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "Retard repeté", "2", "20", "Erreur de saisie", "https://wa.me/2290195280086", "+229 01 95 28 00 86"],
    metaCreationPayload: buildMetaPayload("sanction_cancelled_v2", 'fr', 'UTILITY', 'TEXT', "Sanction annulée", "Bonjour Mme/M. {{1}},\n \nNous vous informons que la sanction notifiée à *{{2}}* au sein de {{3}} a été annulée.\n \nFaute initiale : {{4}}\nPoints restitués : {{5}}\nNouvelle conduite : {{6}}/20\nMotif d'annulation : {{7}}\n \n\nWhatsApp de l'école : {{8}}\nAppeler l'école : {{9}}\n\nCordialement,\nLa Direction", ["ADANDE Paul", "Aicha ADANDE", "CSPEB", "Retard repeté", "2", "20", "Erreur de saisie", "https://wa.me/2290195280086", "+229 01 95 28 00 86"], true),
  },
];

/** Retrouve une définition de modèle par sa clé. */
export function getCloudTemplate(templateKey: string): CloudTemplateDef | undefined {
  return WHATSAPP_CLOUD_TEMPLATES.find((t) => t.templateKey === templateKey);
}

/**
 * Construit les `components` d'un appel d'envoi Meta pour un modèle du
 * catalogue v2.1 : header (PDF joint si DOCUMENT — handle fourni par l'appelant
 * via variables.__header_document_handle), body (paramètres positionnels dans
 * l'ordre de bodyVariables) et bouton « Consulter le site » (sous-domaine).
 * @param variables valeurs indexées par nom sémantique (parent_name, eleve…)
 * @param schoolSubdomain sous-domaine de l'école (paramètre du bouton)
 */
export function buildCloudSendComponents(
  def: CloudTemplateDef,
  variables: Record<string, string>,
  schoolSubdomain?: string,
): Record<string, any>[] {
  const components: Record<string, any>[] = [];
  // ⭐ 2026-12-20 — header DOCUMENT (modèles _pdf) : handle resumable upload
  //    (__header_document_handle) OU lien public direct du PDF
  //    (__header_document_link — https://downloads.academiahelm.com/…). Le
  //    lien évite un upload par envoi quand le PDF est déjà archivé en R2/S3.
  // ⭐ FIX « sans nom » (retour promoteur 20/12) : sans champ `filename`,
  //    WhatsApp affiche le document « sans nom » dans la conversation. Le nom
  //    vient de __header_document_filename (fourni par l'appelant — bulletin
  //    visé, reçu-<numéro>.pdf…) ; repli : dernier segment du lien public.
  const rawDocName =
    variables.__header_document_filename
    || (variables.__header_document_link
      ? decodeURIComponent(
          String(variables.__header_document_link).split('?')[0].split('/').pop() || '',
        )
      : '')
    || def.headerDocLabel
    || 'document.pdf';
  const docFilename = /\.[a-z0-9]{2,5}$/i.test(rawDocName)
    ? rawDocName
    : `${rawDocName}.pdf`;
  if (def.headerType === 'DOCUMENT' && variables.__header_document_handle) {
    components.push({
      type: 'header',
      parameters: [{ type: 'document', document: { id: variables.__header_document_handle, filename: docFilename } }],
    });
  } else if (def.headerType === 'DOCUMENT' && variables.__header_document_link
             && /^https:\/\//.test(variables.__header_document_link)) {
    components.push({
      type: 'header',
      parameters: [{ type: 'document', document: { link: variables.__header_document_link, filename: docFilename } }],
    });
  }
  const parameters = def.bodyVariables.map((name, idx) => {
    const value =
      variables[name]
      ?? variables[`var_${idx + 1}`]
      ?? variables[String(idx + 1)]
      ?? '';
    return { type: 'text', text: value };
  });
  components.push({ type: 'body', parameters });
  // ⭐ FIX #132018 (2026-12-23, retour promoteur — « identifiants parents :
  //    (#132018) There's an issue with the parameters in your template ») :
  //    le composant `button` n'est envoyé QUE si le bouton URL du modèle
  //    APPROUVÉ porte une VARIABLE ({{1}}). Les modèles à bouton URL FIXE
  //    (compte_parent_bienvenue_v3 → https://academiahelm.com/dl,
  //    hasVariable:false) ne doivent recevoir AUCUN paramètre de bouton :
  //    Meta rejette #132018 sinon — tout envoi réel échouait. Les modèles
  //    historiques (v2, décisions… « /s/{{1}} ») gardent le paramètre
  //    sous-domaine. Index 0 = le 1er bouton (URL) ; les QUICK_REPLY ne
  //    prennent jamais de paramètre.
  if (def.buttonUrl && /\{\{\s*\d+\s*\}\}/.test(def.buttonUrl)) {
    const sub = schoolSubdomain || variables.school_subdomain || '';
    components.push({
      type: 'button',
      sub_type: 'url',
      index: '0',
      parameters: [{ type: 'text', text: sub }],
    });
  }
  return components;
}

/**
 * Rend le corps du modèle avec les variables pour l'aperçu/audit (message du log).
 * Corps POSITIONNELS {{1}}..{{N}} : substitution par indice d'après
 * bodyVariables (les alias nommés des modèles historiques restent acceptés).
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
    out = out.split(`{{${idx + 1}}}`).join(safeValue);
    out = out.split(`{{${name}}}`).join(safeValue);
  });
  return out;
}

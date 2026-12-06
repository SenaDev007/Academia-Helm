import { PrismaService } from '../database/prisma.service';

/**
 * ============================================================================
 * LOT 220 — INDICE « DERNIER EMAIL D'IDENTIFIANTS » SUR ÉCHEC DE CONNEXION
 * ============================================================================
 *
 * Contexte (CSP Mon Avenir N'Dali, 2026-12-05/06) : la direction a renvoyé
 * 6 fois les identifiants d'un personnel en 5 heures (13h27 → 18h04).
 * Chaque renvoi génère un NOUVEAU mot de passe qui invalide le précédent.
 * Résultat : 6 emails quasi identiques (même objet) dans la boîte de
 * l'utilisateur → il copie le mot de passe d'un ANCIEN email →
 * « identifiant ou mot de passe incorrect » alors que le compte est valide.
 *
 * Ce helper interroge le journal des emails (EmailLog) pour trouver la
 * date/heure exacte du DERNIER email d'identifiants envoyé à cette adresse,
 * afin d'afficher, au moment exact de l'échec :
 *   « Dernier email d'identifiants envoyé le 05/12 à 19h04 — utilisez le
 *    mot de passe de l'email le PLUS RÉCENT (objet « 🔑 NOUVEAU mot de passe ») »
 *
 * L'heure est affichée en heure d'Afrique de l'Ouest (UTC+1) — le même
 * fuseau que celui utilisé par Gmail pour afficher les emails reçus
 * (les écoles de la plateforme sont au Bénin/Togo). Les timestamps
 * EmailLog.createdAt sont stockés en UTC (convention Prisma/Neon).
 */

/** Formatage UTC+1 (Africa/Porto_Novo) sans dépendre de la TZ du process. */
function formatWestAfricaStamp(date: Date): { date: string; time: string } {
  const local = new Date(date.getTime() + 60 * 60 * 1000); // UTC+1
  const dd = String(local.getUTCDate()).padStart(2, '0');
  const mm = String(local.getUTCMonth() + 1).padStart(2, '0');
  const hh = String(local.getUTCHours()).padStart(2, '0');
  const min = String(local.getUTCMinutes()).padStart(2, '0');
  return { date: `${dd}/${mm}`, time: `${hh}h${min}` };
}

/**
 * Retourne un fragment de message (préfixé d'une espace) indiquant la date
 * et l'heure du dernier email d'identifiants envoyé à cette adresse, ou ''
 * si aucun email n'est trouvé (ou en cas d'erreur — jamais de crash sur
 * ce chemin d'authentification).
 */
export async function buildLastCredentialHint(
  prisma: PrismaService,
  email: string,
): Promise<string> {
  try {
    if (!email) return '';
    const last = await prisma.emailLog.findFirst({
      where: {
        recipient: { equals: email, mode: 'insensitive' },
        // ⭐ subCategory posés par staff-credential.service.sendCredentialEmail
        //    (plus fiable que le sujet : le sujet change au LOT 220).
        subCategory: {
          in: ['reinitialisation_identifiants_staff', 'creation_identifiants_staff'],
        },
      },
      orderBy: { createdAt: 'desc' },
      select: { createdAt: true },
    });
    if (!last?.createdAt) return '';
    const { date, time } = formatWestAfricaStamp(last.createdAt);
    return (
      ` Dernier email d'identifiants envoyé le ${date} à ${time} (heure locale) : ` +
      `utilisez le mot de passe de l'email le PLUS RÉCENT (objet « 🔑 NOUVEAU mot de passe »).`
    );
  } catch {
    // Chemin d'authentification : ne jamais faire échouer un 401 en 500.
    return '';
  }
}

/**
 * ⭐ LOT 222 — variante MULTI-CANDIDATS : quand un matricule peut résoudre
 * vers PLUSIEURS comptes (email du Staff RH ≠ email du Teacher pédagogique,
 * après un changement d'adresse dans un seul des deux modules), le hint doit
 * refléter le compte le PLUS RÉCEMMENT approvisionné — sinon l'utilisateur
 * voit « dernier email envoyé le 10/09 » alors que la régénération de
 * la veille a bien envoyé un email (cas réel Joseph CHALLA / CSP Mon Avenir
 * Plus N'Dali, 2026-12-06). On prend donc le EmailLog d'identifiants LE PLUS
 * RÉCENT parmi tous les candidats.
 */
export async function buildLastCredentialHintBest(
  prisma: PrismaService,
  emails: string[],
): Promise<string> {
  try {
    const list = (emails || [])
      .map((e) => (e || '').trim())
      .filter(Boolean);
    if (list.length === 0) return '';
    const last = await prisma.emailLog.findFirst({
      where: {
        recipient: { in: list, mode: 'insensitive' },
        subCategory: {
          in: ['reinitialisation_identifiants_staff', 'creation_identifiants_staff'],
        },
      },
      orderBy: { createdAt: 'desc' },
      select: { createdAt: true },
    });
    if (!last?.createdAt) return '';
    const { date, time } = formatWestAfricaStamp(last.createdAt);
    return (
      ` Dernier email d'identifiants envoyé le ${date} à ${time} (heure locale) : ` +
      `utilisez le mot de passe de l'email le PLUS RÉCENT (objet « 🔑 NOUVEAU mot de passe »).`
    );
  } catch {
    return '';
  }
}

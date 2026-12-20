/**
 * ============================================================================
 * BOOT CATCH-UP — rattrapage au démarrage, ZÉRO tâche programmée
 * ============================================================================
 *
 * ⭐ AUDIT SOMMEIL STRICT (2026-12-20, docs/NEON-COST-AUDIT.md §8) —
 *    remplace TOUS les @Cron / @Interval de l'API.
 *
 * Contrainte produit (promoteur, mode « endormi » Railway + Neon activé) :
 *   « Il n'y a personne connecté → la base de données et le backend ne doivent
 *    pas être actifs. » Un cron qui tire à heure fixe (02:00, 08:00, toutes
 *    les 6 h…) réveille Neon dès que le conteneur survit à sa fenêtre
 *    d'inactivité, et n'est de toute façon JAMAIS exécuté quand le conteneur
 *    dort (Railway scale-to-zero tue le process) — il ne sert donc à rien,
 *    sauf à réveiller pour rien.
 *
 * Nouveau mécanisme : chaque job quotidien est exécuté UNE FOIS, peu après le
 * BOOT du conteneur. Le boot n'a lieu que si un utilisateur a réellement
 * réveillé Railway (requête entrante) ou lors d'un déploiement → l'activité
 * générée est strictement « causée par un utilisateur », jamais périodique.
 * Chaque job reste responsable de son idempotence (anti-doublon natif :
 * comptaAutoExportLastSent, billingReminderLog, flags follow-up, transitions
 * d'état atomiques, deleteMany filtré…).
 * ============================================================================
 */

import { Logger } from '@nestjs/common';

/**
 * Exécute `job` une seule fois, `delayMs` après le démarrage du module
 * (fire-and-forget : ne bloque pas le boot, n'empêche pas l'arrêt du process).
 *
 * @param logger    logger du service hôte
 * @param name      nom du job (logs)
 * @param delayMs   délai après boot — décaler les jobs entre eux (10–90 s)
 *                  pour éviter un troupeau de requêtes au démarrage
 * @param job       tâche à exécuter (doit être idempotente)
 */
export function scheduleBootCatchup(
  logger: Logger,
  name: string,
  delayMs: number,
  job: () => Promise<void>,
): void {
  const timer = setTimeout(() => {
    job().catch((e: any) =>
      logger.warn(`[boot-catchup] ${name} : ${e?.message ?? e}`),
    );
  }, Math.max(0, delayMs));
  (timer as any).unref?.(); // ne retient pas l'arrêt du process
}

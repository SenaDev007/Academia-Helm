import { Injectable } from '@nestjs/common';

/**
 * ============================================================================
 * WHATSAPP QUEUE SIGNAL — Signal événementiel « un message vient d'être enfilé »
 * ============================================================================
 *
 * ⭐ AUDIT SOMMEIL NEON (2026-12-20, cf. docs/NEON-COST-AUDIT.md §7) :
 *    le worker WhatsApp drainait la file TOUTES LES 2 SECONDES
 *    (43 200 requêtes/jour) et maintenait le compute Neon éveillé 24h/24 —
 *    l'autosuspend (5 min) n'était jamais atteint, même sans aucun utilisateur.
 *
 *    Désormais : l'enfilage d'un message (whatsappLog.create QUEUED) DÉCLENCHE
 *    le drain en temps réel via ce signal (latence d'envoi inchangée), et le
 *    worker retombe dans un balayage de rattrapage 6 h quand la file est vide —
 *    zéro requête périodique < 6 h, la base peut dormir.
 *
 * Service volontairement sans dépendances : il est injecté à la fois dans
 * WhatsAppCloudService (producteur) et WhatsAppWorkerService (consommateur),
 * ce qui évite une dépendance circulaire entre les deux services.
 * ============================================================================
 */
@Injectable()
export class WhatsAppQueueSignalService {
  private handler: (() => void) | null = null;

  /** Appelé par le worker au démarrage pour s'abonner au signal. */
  register(handler: () => void): void {
    this.handler = handler;
  }

  /** Appelé par le producteur à chaque enfilage d'un message QUEUED. */
  notify(): void {
    try {
      this.handler?.();
    } catch {
      // Le signal ne doit JAMAIS faire échouer l'enfilage du message.
    }
  }
}

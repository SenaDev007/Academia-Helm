import { Logger } from '@nestjs/common';
import type { Request, Response, NextFunction } from 'express';

/**
 * ============================================================================
 * PING TRACE — traçage des « pingeurs » des routes de diagnostic publiques
 * ============================================================================
 *
 * ⭐ 2026-12-25 — audit sommeil (docs/NEON-COST-AUDIT.md §9) :
 *    « site en pause, personne actif, pourtant Railway et Neon ne dorment pas ».
 *    Le code API est propre (passe STRICTE §8 : zéro tâche programmée), donc le
 *    réveil ne peut venir que d'un ping entrant. Ce middleware loggue CHAQUE
 *    requête GET/HEAD sur les routes de diagnostic publiques (/, /health,
 *    /api/health, /api/health/db, /api/ready, /ping…) avec IP réelle et
 *    User-Agent → le pingeur externe devient visible dans les logs Railway
 *    (cadence + chemin + origine), y compris quand il frappe /api/ready qui
 *    exécute SELECT 1 (réveil Neon à chaque appel).
 *
 * - Zéro effet sur les réponses (pass-through pur, aucune requête SQL).
 * - Volume : une sonde toutes les X minutes = 1440/X lignes/jour maximum par
 *   sonde — négligeable, et la cadence EST le signal de diagnostic recherché.
 * - Retirer ce middleware une fois le pingeur identifié/éradiqué si souhaité.
 * ============================================================================
 */

const logger = new Logger('PingTrace');

/** Routes de diagnostic publiques — cibles typiques d'un monitor externe. */
const TRACE_PATTERNS: RegExp[] = [
  /^\/+$/, // racine « / » (Railway healthchecks, UptimeRobot par défaut)
  /\/health$/, // /health et /api/health (liveness, zéro SQL)
  /\/health\/db$/, // /api/health/db (ping DB réel — réveil Neon)
  /\/ready$/, // /ready et /api/ready (SELECT 1 — réveil Neon à CHAQUE appel)
  /^\/ping/, // /ping, /ping/* (sondes maison)
];

export function pingTrace() {
  return (req: Request, res: Response, next: NextFunction): void => {
    try {
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        next();
        return;
      }
      const path = (req.originalUrl || req.url || '/').split('?')[0];
      const hitsDb = /\/(ready|health\/db)$/.test(path);
      if (TRACE_PATTERNS.some((re) => re.test(path))) {
        const cfIp = req.headers['cf-connecting-ip'];
        const xff = req.headers['x-forwarded-for'];
        const ip =
          (typeof cfIp === 'string' && cfIp) ||
          (typeof xff === 'string' && xff.split(',')[0].trim()) ||
          req.ip ||
          '?';
        const ua = String(req.headers['user-agent'] || '-').slice(0, 140);
        logger.log(
          `GET ${path} — ip=${ip} ua="${ua}"${hitsDb ? ' — SQL (réveil Neon)' : ''}`,
        );
      }
    } catch {
      // le traçage ne doit JAMAIS casser une requête
    }
    next();
  };
}

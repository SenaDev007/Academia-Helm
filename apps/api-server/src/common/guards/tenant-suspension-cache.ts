/**
 * ============================================================================
 * TENANT SUSPENSION CACHE — cache partagé du statut de suspension
 * ============================================================================
 *
 * ⭐ 2026-12-04 (batch 211) — le TenantSuspensionGuard mettait le statut en
 *    cache 30 s : juste après un renouvellement (espèces/OTP ou back-office),
 *    l'école restait bloquée en lecture seule jusqu'à 30 s — alors que la
 *    promesse du flux est « l'application est rétablie immédiatement ».
 *
 * Ce service injectable porte le cache (tenantId → suspended) et expose :
 *   - get(tenantId) / set(tenantId, suspended) — utilisés par la garde ;
 *   - markActive(tenantId) — invalidation immédiate appelée par les services
 *     de renouvellement (RenewalOtpService.confirmRenewalWithOtp,
 *     SubscriptionLifecycleService.renewFromCash / renewSubscription /
 *     réactivation back-office) dès que l'abonnement redevient ACTIVE.
 */

import { Injectable, Logger } from '@nestjs/common';

/** Durée du cache du statut de suspension (ms). */
export const SUSPENSION_CACHE_TTL_MS = 30_000;

interface CacheEntry {
  suspended: boolean;
  cachedAt: number;
}

@Injectable()
export class TenantSuspensionCache {
  private readonly logger = new Logger(TenantSuspensionCache.name);
  private readonly cache = new Map<string, CacheEntry>();

  /** Lecture du cache (null = pas de valeur fraîche). */
  get(tenantId: string): CacheEntry | null {
    const entry = this.cache.get(tenantId);
    if (entry && Date.now() - entry.cachedAt < SUSPENSION_CACHE_TTL_MS) {
      return entry;
    }
    return null;
  }

  /** Écriture du cache. */
  set(tenantId: string, suspended: boolean): void {
    this.cache.set(tenantId, { suspended, cachedAt: Date.now() });
  }

  /**
   * ⭐ Invalidation immédiate : le tenant vient d'être renouvelé/réactivé —
   * on force « non suspendu » pour que la garde laisse repasser les écritures
   * sans attendre l'expiration du TTL.
   */
  markActive(tenantId: string): void {
    this.set(tenantId, false);
    this.logger.log(`Cache suspension invalidé — tenant ${tenantId} redevient actif (écritures rétablies immédiatement)`);
  }

  /** Invalidation pure (prochain accès re-interroge la base). */
  invalidate(tenantId: string): void {
    this.cache.delete(tenantId);
  }
}

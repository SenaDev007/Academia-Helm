/**
 * ⭐ 2026-12-04 (batch 211) — module GLOBAL du cache de suspension :
 * une SEULE instance partagée entre la TenantSuspensionGuard (AppModule) et
 * les services de renouvellement (BillingModule) — c'est ce qui permet à
 * RenewalOtpService / SubscriptionLifecycleService d'appeler
 * cache.markActive(tenantId) et de lever la lecture seule instantanément.
 */

import { Global, Module } from '@nestjs/common';
import { TenantSuspensionCache } from './tenant-suspension-cache';

@Global()
@Module({
  providers: [TenantSuspensionCache],
  exports: [TenantSuspensionCache],
})
export class TenantSuspensionCoreModule {}

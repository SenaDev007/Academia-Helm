import { Module } from '@nestjs/common';
import { MediaController } from './media.controller';
import { ImageOptimizationService } from './image-optimization.service';
// ⭐ PERF 2026-12 — réparation automatique des photos plein format historiques
//    (plainte « chargement des données > minutes »). Idempotent, rate-limité,
//    fail-open : voir photo-thumbnail-backfill.service.ts.
import { PhotoThumbnailBackfillService } from './photo-thumbnail-backfill.service';

@Module({
  controllers: [MediaController],
  providers: [ImageOptimizationService, PhotoThumbnailBackfillService],
  exports: [ImageOptimizationService],
})
export class MediaModule {}

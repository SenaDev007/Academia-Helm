import { Module } from '@nestjs/common';
import { DashboardController } from './dashboard.controller';
import { DashboardService } from './dashboard.service';
import { MobileBffModule } from '../mobile-bff/mobile-bff.module';
// PrismaService retiré — fourni globalement par DatabaseModule (@Global)

@Module({
  imports: [
    // ⭐ 2026-12-17 — grade-analytics du WEB délègue au MobileBffService
    // (une seule implémentation de l'analytics des notes pour web + mobile).
    MobileBffModule,
  ],
  controllers: [DashboardController],
  providers: [DashboardService],
  exports: [DashboardService],
})
export class DashboardModule {}

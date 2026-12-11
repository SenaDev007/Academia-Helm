/**
 * ============================================================================
 * MOBILE BFF MODULE — BFF dédié à l'application mobile (indépendant de Vercel)
 * ============================================================================
 *
 * ⭐ 2026-12-11 (demande promoteur) : « Est-ce qu'il n'y a pas un moyen pour
 *    qu'on puisse avoir un BFF du moins propre à l'application mobile pour que
 *    l'application mobile puisse avoir facilement accès à l'API directe, à la
 *    base, au backend ? »
 *
 * Ce module héberge dans l'API NestJS (Railway) les agrégations que le mobile
 * allait chercher sur le BFF Vercel du web. Déployé avec l'API existante :
 * AUCUNE nouvelle infrastructure, AUCUNE dépendance à Vercel pour le mobile.
 */

import { Module } from '@nestjs/common';
import { MobileBffController } from './mobile-bff.controller';
import { MobileBffService } from './mobile-bff.service';
import { ConnectBffController } from './connect-bff.controller';
import { StudentsModule } from '../students/students.module';
import { CommunicationModule } from '../communication/communication.module';
// PrismaService fourni globalement par DatabaseModule (@Global)

@Module({
  imports: [
    StudentsModule, // StudentsPrismaService (abandons — parité web)
    // ⭐ 2026-12-11 — Helm Connect : ChatService exporté par CommunicationModule
    //    pour l'agrégat bootstrap du mobile (conversations + non-lus +
    //    invitations en UN appel — parité de données avec le web).
    CommunicationModule,
  ],
  controllers: [MobileBffController, ConnectBffController],
  providers: [MobileBffService],
  exports: [MobileBffService],
})
export class MobileBffModule {}

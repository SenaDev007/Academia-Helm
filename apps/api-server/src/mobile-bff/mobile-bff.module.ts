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
import { StudentsModule } from '../students/students.module';
// PrismaService fourni globalement par DatabaseModule (@Global)

@Module({
  imports: [StudentsModule], // StudentsPrismaService (abandons — parité web)
  controllers: [MobileBffController],
  providers: [MobileBffService],
  exports: [MobileBffService],
})
export class MobileBffModule {}

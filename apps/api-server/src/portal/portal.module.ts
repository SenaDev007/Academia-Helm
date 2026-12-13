/**
 * ============================================================================
 * PORTAL MODULE - MODULE D'ACCÈS MULTI-PORTAILS
 * ============================================================================
 */

import { Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { ConfigModule, ConfigService } from '@nestjs/config';
import { SchoolSearchService } from './services/school-search.service';
import { PortalSessionService } from './services/portal-session.service';
import { OrionInitService } from './services/orion-init.service';
import { PortalAuthService } from './services/portal-auth.service';
import { MapStatsService } from './services/map-stats.service';
import { PublicPlatformStatsService } from './services/public-platform-stats.service';
import { PublicPortalController } from './controllers/public-portal.controller';
import { PublicPlatformReviewsController } from './controllers/public-platform-reviews.controller';
import { PublicPlatformStatsController } from './controllers/public-platform-stats.controller';
import { PlatformMarketingReviewService } from './services/platform-marketing-review.service';
import { PortalController } from './controllers/portal.controller';
import { PortalLogController } from './controllers/portal-log.controller';
import { PortalAuthController } from './controllers/portal-auth.controller';
import { PortalSwitchController } from './controllers/portal-switch.controller';
import { PortalSwitchService } from './services/portal-switch.service';
import { OrionModule } from '../orion/orion.module';
import { CommunicationModule } from '../communication/communication.module';

@Module({
  imports: [
    JwtModule.registerAsync({
      imports: [ConfigModule],
      useFactory: async (configService: ConfigService) => ({
        secret: configService.get<string>('JWT_SECRET', 'your-secret-key-change-in-production'),
        signOptions: {
          expiresIn: '24h',
        },
      }),
      inject: [ConfigService],
    }),
    OrionModule,
    CommunicationModule,
  ],
  providers: [
    PlatformMarketingReviewService,
    SchoolSearchService,
    PortalSessionService,
    OrionInitService,
    PortalAuthService,
    MapStatsService,
    PublicPlatformStatsService,
    PortalSwitchService,
  ],
  controllers: [
    PublicPlatformReviewsController,
    PublicPortalController,
    PublicPlatformStatsController,
    PortalController,
    PortalAuthController,
    PortalLogController,
    PortalSwitchController,
  ],
  exports: [
    SchoolSearchService,
    PortalSessionService,
    OrionInitService,
    PortalAuthService,
    MapStatsService,
    PortalSwitchService,
  ],
})
export class PortalModule {}

import { Module } from '@nestjs/common';
import { CenseurController } from './censeur.controller';
import { CenseurService } from './censeur.service';

@Module({
  controllers: [CenseurController],
  providers: [CenseurService],
  exports: [CenseurService],
})
export class CenseurModule {}

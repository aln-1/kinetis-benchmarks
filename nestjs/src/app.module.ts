import { Module } from '@nestjs/common';

import { BenchController } from './bench.controller';
import { Database } from './database';
import { FortuneRepository } from './fortune.repository';
import { WorldRepository } from './world.repository';

@Module({
  controllers: [BenchController],
  providers: [Database, WorldRepository, FortuneRepository],
})
export class AppModule {}

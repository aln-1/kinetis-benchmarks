import { Controller, Get, Header, Query, Render } from '@nestjs/common';

import { Fortune, FortuneRepository, compareCodePoints } from './fortune.repository';
import { clampQueries } from './settings';
import { World, WorldRepository, randomId } from './world.repository';

@Controller()
export class BenchController {
  constructor(
    private readonly worlds: WorldRepository,
    private readonly fortunes: FortuneRepository,
  ) {}

  // An explicit header, because Fastify would otherwise send
  // "text/plain; charset=utf-8" for a string body.
  @Get('plaintext')
  @Header('Content-Type', 'text/plain')
  plaintext(): string {
    return 'Hello, World!';
  }

  // Serialised by Fastify's default JSON.stringify (no response schema).
  @Get('json')
  json(): { message: string } {
    return { message: 'Hello, World!' };
  }

  @Get('db')
  single(): Promise<World> {
    return this.worlds.find(randomId());
  }

  // queries is taken as a raw string and clamped by hand, so "foo" yields
  // one row instead of a validation error.
  @Get('queries')
  queries(@Query('queries') queries?: string | string[]): Promise<World[]> {
    return this.worlds.findRandom(clampQueries(queries));
  }

  @Get('updates')
  async updates(@Query('queries') queries?: string | string[]): Promise<World[]> {
    const worlds = await this.worlds.findRandom(clampQueries(queries));
    for (const world of worlds) {
      world.randomNumber = randomId();
    }
    await this.worlds.updateEach(worlds);
    return worlds;
  }

  @Get('fortunes')
  @Render('fortunes.hbs')
  async fortune(): Promise<{ fortunes: Fortune[] }> {
    const fortunes = await this.fortunes.all();
    fortunes.push({ id: 0, message: 'Additional fortune added at request time.' });
    fortunes.sort((a, b) => compareCodePoints(a.message, b.message));
    return { fortunes };
  }
}

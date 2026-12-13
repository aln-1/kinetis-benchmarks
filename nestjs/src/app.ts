import { join } from 'node:path';

import type { NestFastifyApplication } from '@nestjs/platform-fastify';
import Handlebars from 'handlebars';

/**
 * Everything main.ts and the tests both apply to a Nest application on the
 * Fastify adapter: Handlebars templates through @fastify/view, compiled
 * once and cached (production), HTML-escaped by Handlebars' {{ }}.
 */
export function configureApp(app: NestFastifyApplication): NestFastifyApplication {
  app.setViewEngine({
    engine: { handlebars: Handlebars },
    // Compiled to dist/src/ (image) or dist-test/src/ (tests): views/ is
    // two levels up from either.
    root: join(__dirname, '..', '..', 'views'),
    production: true,
  });
  return app;
}

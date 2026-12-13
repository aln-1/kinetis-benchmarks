import cluster from 'node:cluster';

import { NestFactory } from '@nestjs/core';
import { FastifyAdapter, NestFastifyApplication } from '@nestjs/platform-fastify';

import { configureApp } from './app';
import { AppModule } from './app.module';
import { sizingFromEnv } from './settings';

const PORT = 8080;
const SHUTDOWN_GRACE_MS = 5000;

/**
 * Worker: one Nest application on one event loop, listening on the port
 * the cluster primary shares among all workers.
 */
async function runWorker(): Promise<void> {
  const app = await NestFactory.create<NestFastifyApplication>(
    AppModule,
    new FastifyAdapter({ logger: false }),
    { logger: false },
  );
  configureApp(app);
  app.enableShutdownHooks();
  await app.listen(PORT, '0.0.0.0');
}

/**
 * Primary: forks APP_CORES workers and does no request work itself. Node's
 * default cluster scheduling on Linux (SCHED_RR) has the primary accept
 * each connection and hand it to the workers in turn. A worker that dies
 * stops the whole container, so a run never measures fewer workers than
 * it reports.
 */
function runPrimary(): void {
  // Validated here, once, so a bad APP_CORES/DB_POOL_SIZE fails before any
  // fork. Every worker gets the resolved APP_CORES, so all of them divide
  // DB_POOL_SIZE by the number actually started.
  const sizing = sizingFromEnv();
  const env = { APP_CORES: String(sizing.appCores), DB_POOL_SIZE: String(sizing.dbPoolSize) };

  let alive = 0;
  let stopping = false;
  let exitCode = 0;

  const stop = (code: number): void => {
    exitCode = Math.max(exitCode, code);
    if (stopping) {
      return;
    }
    stopping = true;
    for (const worker of Object.values(cluster.workers ?? {})) {
      worker?.process.kill('SIGTERM');
    }
    setTimeout(() => process.exit(exitCode), SHUTDOWN_GRACE_MS).unref();
  };

  cluster.on('exit', (worker, code, signal) => {
    alive--;
    if (!stopping) {
      console.error(`nestjs: worker ${worker.process.pid} exited (${signal ?? code}), stopping`);
      stop(1);
    }
    if (alive === 0) {
      process.exit(exitCode);
    }
  });

  // PID 1 in the container gets no default signal handlers.
  process.on('SIGTERM', () => stop(0));
  process.on('SIGINT', () => stop(0));

  for (let i = 0; i < sizing.appCores; i++) {
    cluster.fork(env);
    alive++;
  }
}

if (cluster.isPrimary) {
  runPrimary();
} else {
  runWorker().catch((error: unknown) => {
    console.error('nestjs: worker failed to start', error);
    process.exit(1);
  });
}

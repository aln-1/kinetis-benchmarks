import { Injectable, OnApplicationShutdown } from '@nestjs/common';
import { createPool, Pool } from 'mysql2/promise';

import { databaseFromEnv, sizingFromEnv } from './settings';

/**
 * The worker process's mysql2 pool. Each cluster worker builds its own,
 * capped at floor(DB_POOL_SIZE / APP_CORES) connections, so the total
 * across workers stays within DB_POOL_SIZE. Connections open lazily, as
 * fastapi's SQLAlchemy pool does, and are kept once opened (maxIdle
 * defaults to connectionLimit). When one request asks for more statements
 * than the cap (N goes up to 500), the extra ones wait in the pool's
 * queue for a returned connection rather than failing.
 *
 * Autocommit stays on (the server default, like the PHP targets' PDO
 * default), so every SELECT and UPDATE commits on its own.
 *
 * MySQL 8.4's caching_sha2_password needs an RSA public-key exchange on a
 * user's first login after the server starts. mysql2 implements it but
 * refuses it without TLS by default (PUBLIC_KEY_RETRIEVAL_NOT_ALLOWED), so
 * a cold server would reject every connection; allowPublicKeyRetrieval
 * turns it on, as fastapi does for asyncmy.
 */
@Injectable()
export class Database implements OnApplicationShutdown {
  readonly pool: Pool;

  constructor() {
    const db = databaseFromEnv();
    this.pool = createPool({
      host: db.host,
      port: db.port,
      user: db.user,
      password: db.password,
      database: db.name,
      charset: 'utf8mb4',
      allowPublicKeyRetrieval: true,
      connectionLimit: sizingFromEnv().poolSizePerProcess,
      waitForConnections: true,
      queueLimit: 0,
    });
  }

  async onApplicationShutdown(): Promise<void> {
    await this.pool.end();
  }
}

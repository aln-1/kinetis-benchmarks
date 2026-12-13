import { Injectable } from '@nestjs/common';
import type { RowDataPacket } from 'mysql2/promise';

import { Database } from './database';

export interface World {
  id: number;
  randomNumber: number;
}

export const MAX_ID = 10000;

// Hand-written, parameterised SQL. pool.execute() prepares each statement
// once per connection (mysql2's statement cache) and then only binds.
export const SELECT_WORLD = 'SELECT id, randomNumber FROM world WHERE id = ?';
export const UPDATE_WORLD = 'UPDATE world SET randomNumber = ? WHERE id = ?';

export function randomId(): number {
  return Math.floor(Math.random() * MAX_ID) + 1;
}

@Injectable()
export class WorldRepository {
  constructor(private readonly db: Database) {}

  // pool.execute() takes its own pooled connection per call, so the calls
  // findRandom() starts together run in parallel, like Kinetis'
  // concurrently(); one SELECT per row.
  async find(id: number): Promise<World> {
    const [rows] = await this.db.pool.execute<(World & RowDataPacket)[]>(SELECT_WORLD, [id]);
    const row = rows[0];
    return { id: row.id, randomNumber: row.randomNumber };
  }

  findRandom(count: number): Promise<World[]> {
    const pending: Promise<World>[] = new Array(count);
    for (let i = 0; i < count; i++) {
      pending[i] = this.find(randomId());
    }
    return Promise.all(pending);
  }

  // One single-row UPDATE per row, each on its own pooled connection, all
  // in flight at once; always sent, even when the value is unchanged.
  // Nothing is batched. Autocommit commits each on its own.
  async updateEach(worlds: readonly World[]): Promise<void> {
    await Promise.all(
      worlds.map((world) => this.db.pool.execute(UPDATE_WORLD, [world.randomNumber, world.id])),
    );
  }
}

import { Injectable } from '@nestjs/common';
import type { RowDataPacket } from 'mysql2/promise';

import { Database } from './database';

export interface Fortune {
  id: number;
  message: string;
}

export const SELECT_FORTUNES = 'SELECT id, message FROM fortune';

/**
 * Orders strings by code point, which is UTF-8 byte order (what PHP's <=>,
 * Go, Rust and Python sort these messages by). JavaScript's own < compares
 * UTF-16 code units, which puts U+E000..U+FFFF after astral characters;
 * shifting the code units as below restores code point order.
 */
export function compareCodePoints(a: string, b: string): number {
  const length = Math.min(a.length, b.length);
  for (let i = 0; i < length; i++) {
    let x = a.charCodeAt(i);
    let y = b.charCodeAt(i);
    if (x !== y) {
      if (x >= 0xd800 && y >= 0xd800) {
        x = x >= 0xe000 ? x - 0x800 : x + 0x2000;
        y = y >= 0xe000 ? y - 0x800 : y + 0x2000;
      }
      return x - y;
    }
  }
  return a.length - b.length;
}

@Injectable()
export class FortuneRepository {
  constructor(private readonly db: Database) {}

  async all(): Promise<Fortune[]> {
    const [rows] = await this.db.pool.execute<(Fortune & RowDataPacket)[]>(SELECT_FORTUNES);
    return rows.map((row) => ({ id: row.id, message: row.message }));
  }
}

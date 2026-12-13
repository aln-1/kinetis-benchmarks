/**
 * Endpoint tests on the real Nest application and Fastify adapter, with
 * the Database provider replaced by a stub pool, so no MySQL is needed.
 * Requests go through Fastify's inject() (light-my-request).
 *
 * Run in docker, from the repo root:
 *   docker build --target build -t kb-nestjs-build nestjs
 *   docker run --rm kb-nestjs-build npm test
 */

import assert from 'node:assert/strict';
import { after, before, beforeEach, describe, it } from 'node:test';

import { FastifyAdapter, NestFastifyApplication } from '@nestjs/platform-fastify';
import { Test } from '@nestjs/testing';

import { configureApp } from '../src/app';
import { AppModule } from '../src/app.module';
import { Database } from '../src/database';
import { SELECT_FORTUNES, compareCodePoints } from '../src/fortune.repository';
import { clampQueries, sizingFromEnv } from '../src/settings';
import { SELECT_WORLD, UPDATE_WORLD } from '../src/world.repository';

const FORTUNES: [number, string][] = [
  [1, 'fortune: No such file or directory'],
  [2, "A computer scientist is someone who fixes things that aren't broken."],
  [3, 'After enough decimal places, nobody gives a damn.'],
  [4, 'A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1'],
  [5, 'A computer program does what you tell it to do, not what you want it to do.'],
  [6, 'Emacs is a nice operating system, but I prefer UNIX.'],
  [7, 'Any program that runs right is obsolete.'],
  [8, 'A list is only as strong as its weakest link. — Donald Knuth'],
  [9, 'Feature: A bug with seniority.'],
  [10, 'Computers make very fast, very accurate mistakes.'],
  [11, '<script>alert("This should not be displayed in a browser alert box.");</script>'],
  [12, 'Q: What is the equivalent of Viagra for programmers? A: A can of Jolt and a pizza & a deadline.'],
];

/** Answers the three statements and counts statements and overlap. */
class StubPool {
  statements = 0;
  open = 0;
  peakOpen = 0;
  worldSelects = 0;
  fortuneSelects = 0;
  updates: [number, number][] = [];

  reset(): void {
    this.statements = this.open = this.peakOpen = this.worldSelects = this.fortuneSelects = 0;
    this.updates = [];
  }

  async execute(sql: string, params: unknown[] = []): Promise<[unknown, unknown]> {
    this.statements++;
    this.open++;
    this.peakOpen = Math.max(this.peakOpen, this.open);
    // Yield to the event loop, as a MySQL round trip would; statements run
    // one after another would never overlap.
    await new Promise((resolve) => setImmediate(resolve));
    this.open--;
    if (sql === SELECT_WORLD) {
      this.worldSelects++;
      return [[{ id: params[0], randomNumber: 42 }], []];
    }
    if (sql === UPDATE_WORLD) {
      const [randomNumber, id] = params as [number, number];
      this.updates.push([id, randomNumber]);
      return [{ affectedRows: 1 }, []];
    }
    if (sql === SELECT_FORTUNES) {
      this.fortuneSelects++;
      return [FORTUNES.map(([id, message]) => ({ id, message })), []];
    }
    throw new Error(`unexpected statement: ${sql}`);
  }
}

const pool = new StubPool();
let app: NestFastifyApplication;

before(async () => {
  const moduleRef = await Test.createTestingModule({ imports: [AppModule] })
    .overrideProvider(Database)
    .useValue({ pool, onApplicationShutdown: async () => {} })
    .compile();
  app = configureApp(moduleRef.createNestApplication<NestFastifyApplication>(new FastifyAdapter(), { logger: false }));
  await app.init();
  await app.getHttpAdapter().getInstance().ready();
});

after(async () => {
  await app.close();
});

beforeEach(() => pool.reset());

const get = (url: string) => app.inject({ method: 'GET', url });

type Row = { id: number; randomNumber: number };
const isWorld = (row: Row) =>
  Object.keys(row).join(',') === 'id,randomNumber' &&
  Number.isInteger(row.id) && row.id >= 1 && row.id <= 10000 && Number.isInteger(row.randomNumber);

describe('plaintext and json', () => {
  it('/plaintext', async () => {
    const response = await get('/plaintext');
    assert.equal(response.statusCode, 200);
    assert.equal(response.body, 'Hello, World!');
    assert.equal(response.headers['content-type'], 'text/plain');
  });

  it('/json', async () => {
    const response = await get('/json');
    assert.equal(response.statusCode, 200);
    assert.equal(response.body, '{"message":"Hello, World!"}');
    assert.equal(response.headers['content-type'], 'application/json; charset=utf-8');
  });
});

describe('db and queries', () => {
  it('/db runs one SELECT', async () => {
    const response = await get('/db');
    assert.equal(response.statusCode, 200);
    assert.match(response.headers['content-type'] as string, /^application\/json/);
    assert.ok(isWorld(response.json()));
    assert.equal(pool.worldSelects, 1);
    assert.equal(pool.statements, 1);
  });

  for (const [query, rows] of [
    ['', 1], ['?queries=0', 1], ['?queries=foo', 1], ['?queries=501', 500],
    ['?queries=-3', 1], ['?queries=20', 20], ['?queries=', 1], ['?queries=1&queries=7', 7],
  ] as const) {
    it(`/queries${query} -> ${rows} rows, one SELECT each`, async () => {
      const response = await get(`/queries${query}`);
      assert.equal(response.statusCode, 200);
      const body: Row[] = response.json();
      assert.equal(body.length, rows);
      assert.ok(body.every(isWorld));
      assert.equal(pool.worldSelects, rows);
      assert.equal(pool.statements, rows);
    });
  }

  it('/queries runs its SELECTs concurrently', async () => {
    assert.equal((await get('/queries?queries=20')).statusCode, 200);
    assert.equal(pool.peakOpen, 20);
  });
});

describe('updates', () => {
  for (const [query, rows] of [['?queries=0', 1], ['?queries=foo', 1], ['?queries=501', 500]] as const) {
    it(`/updates${query} -> ${rows} rows, one SELECT and one UPDATE each`, async () => {
      const response = await get(`/updates${query}`);
      assert.equal(response.statusCode, 200);
      const body: Row[] = response.json();
      assert.equal(body.length, rows);
      assert.ok(body.every((row) => isWorld(row) && row.randomNumber >= 1 && row.randomNumber <= 10000));
      assert.equal(pool.worldSelects, rows);
      // One UPDATE per row, carrying exactly the values returned: nothing
      // batched, nothing skipped because it is unchanged.
      assert.deepEqual(pool.updates, body.map((row) => [row.id, row.randomNumber]));
      assert.equal(pool.statements, 2 * rows);
    });
  }

  it('/updates runs its SELECTs, then its UPDATEs, concurrently', async () => {
    assert.equal((await get('/updates?queries=20')).statusCode, 200);
    assert.equal(pool.peakOpen, 20);
    assert.equal(pool.updates.length, 20);
  });
});

describe('fortunes', () => {
  it('runs one statement', async () => {
    assert.equal((await get('/fortunes')).statusCode, 200);
    assert.equal(pool.fortuneSelects, 1);
    assert.equal(pool.statements, 1);
  });

  it('is escaped, complete and sorted', async () => {
    const response = await get('/fortunes');
    assert.equal(response.statusCode, 200);
    assert.equal(response.headers['content-type'], 'text/html; charset=utf-8');
    const html = response.body;

    const cells = [...html.matchAll(/<tr><td>(\d+)<\/td><td>(.*?)<\/td><\/tr>/g)].map((m) => [m[1], m[2]]);
    assert.equal(cells.length, FORTUNES.length + 1);
    assert.ok(cells.some(([id, m]) => id === '0' && m === 'Additional fortune added at request time.'));

    // Escaped, never raw.
    assert.ok(!html.includes('<script>'));
    assert.ok(html.includes('&lt;script&gt;alert(&quot;This should not be displayed'));
    assert.ok(html.includes('a pizza &amp; a deadline.'));
    assert.ok(html.includes('aren&#x27;t broken.'));
    assert.ok(html.includes('weakest link. — Donald Knuth'));

    // Sorted by message in byte order (compare the unescaped messages).
    const byId = new Map<number, string>([...FORTUNES, [0, 'Additional fortune added at request time.']]);
    const messages = cells.map(([id]) => byId.get(Number(id)) as string);
    const byteSorted = [...messages].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)));
    assert.deepEqual(messages, byteSorted);
    assert.equal(cells[0][0], '11'); // '<' sorts before letters
    assert.equal(cells[cells.length - 1][0], '1'); // lowercase "fortune: ..." after uppercase
  });

  it('mirrors slim markup', async () => {
    const html = (await get('/fortunes')).body;
    assert.ok(html.startsWith(
      '<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n'
      + '<body>\n<table>\n<tr><th>id</th><th>message</th></tr>\n<tr><td>',
    ));
    assert.ok(html.endsWith('</td></tr>\n</table>\n</body>\n</html>\n'));
    assert.ok(!html.includes('\n\n'));
  });
});

describe('helpers', () => {
  it('clampQueries edge cases', () => {
    assert.equal(clampQueries(undefined), 1);
    assert.equal(clampQueries('1e2'), 100);
    assert.equal(clampQueries('7.9'), 7);
    assert.equal(clampQueries(' 5 '), 5);
    assert.equal(clampQueries('nan'), 1);
    assert.equal(clampQueries('inf'), 1);
    assert.equal(clampQueries('Infinity'), 1);
    assert.equal(clampQueries('0x10'), 1);
    assert.equal(clampQueries('1e999'), 1);
    assert.equal(clampQueries('100000'), 500);
    assert.equal(clampQueries(['3', 'foo']), 1);
  });

  it('compareCodePoints is UTF-8 byte order', () => {
    // U+E000 and U+FFFF sort before an astral character in UTF-8, after
    // its surrogate pair in UTF-16.
    const samples = ['a', 'b', '\u00e9', '\u2014', '\uffff', '\ue000', '\u{1f600}', 'A', '', 'ab', '\u{10000}'];
    const expected = [...samples].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)));
    assert.deepEqual([...samples].sort(compareCodePoints), expected);
  });

  it('pool sizing', () => {
    assert.equal(sizingFromEnv({ APP_CORES: '2' }).poolSizePerProcess, 16);
    const sizing = sizingFromEnv({ APP_CORES: '3', DB_POOL_SIZE: '64' });
    assert.equal(sizing.poolSizePerProcess, 21);
    assert.ok(sizing.poolSizePerProcess * sizing.appCores <= 64);
    assert.throws(() => sizingFromEnv({ APP_CORES: '4', DB_POOL_SIZE: '3' }));
    assert.throws(() => sizingFromEnv({ APP_CORES: '0' }));
    assert.throws(() => sizingFromEnv({ APP_CORES: 'two' }));
  });
});

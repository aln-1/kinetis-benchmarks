/**
 * Process sizing, database settings and the query-count clamp, read from
 * the environment. Free of Nest and driver imports so the rules can be
 * tested on their own.
 */

import { availableParallelism } from 'node:os';

export const MIN_QUERIES = 1;
export const MAX_QUERIES = 500;

type Env = Readonly<Record<string, string | undefined>>;

// The numeric strings PHP's is_numeric() accepts (slim's
// clampedQueryCount(), which fastapi's clamp_queries() mirrors): an
// optional sign, digits with an optional fraction, an optional exponent,
// with surrounding whitespace. Hex, "Infinity", "NaN" and "" are not
// numeric, so they give 1 rather than whatever Number() makes of them.
const NUMERIC = /^\s*[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?\s*$/;

/**
 * Missing or non-numeric -> 1, otherwise truncate to an integer and clamp
 * to 1..500. A repeated parameter (?queries=1&queries=2) arrives as an
 * array; the last value wins, as in PHP and Starlette.
 */
export function clampQueries(raw: string | readonly string[] | undefined): number {
  const value = Array.isArray(raw) ? raw[raw.length - 1] : raw;
  if (typeof value !== 'string' || !NUMERIC.test(value)) {
    return MIN_QUERIES;
  }
  const count = Math.trunc(Number(value));
  if (!Number.isFinite(count)) {
    return MIN_QUERIES;
  }
  return Math.min(Math.max(count, MIN_QUERIES), MAX_QUERIES);
}

export interface Sizing {
  readonly appCores: number;
  readonly dbPoolSize: number;
  /** mysql2 connectionLimit for each worker process. */
  readonly poolSizePerProcess: number;
}

function positiveInt(name: string, raw: string | undefined, fallback: number): number {
  if (raw === undefined || raw === '') {
    return fallback;
  }
  if (!/^\d+$/.test(raw)) {
    throw new Error(`${name} must be a positive integer, got '${raw}'`);
  }
  return Number(raw);
}

/**
 * APP_CORES worker processes (default: the CPUs this process may run on,
 * like nproc) and DB_POOL_SIZE connections in total across all of them
 * (default APP_CORES x 16). Each worker gets floor(DB_POOL_SIZE /
 * APP_CORES), the fastapi rule, so the total never exceeds DB_POOL_SIZE.
 */
export function sizingFromEnv(env: Env = process.env): Sizing {
  const appCores = positiveInt('APP_CORES', env.APP_CORES, availableParallelism());
  if (appCores < 1) {
    throw new Error(`APP_CORES must be >= 1, got ${appCores}`);
  }
  const dbPoolSize = positiveInt('DB_POOL_SIZE', env.DB_POOL_SIZE, appCores * 16);
  // A per-process connectionLimit of 0 would not be a cap at all, so
  // refuse a budget smaller than the process count instead of rounding up.
  if (dbPoolSize < appCores) {
    throw new Error(`DB_POOL_SIZE (${dbPoolSize}) must be >= APP_CORES (${appCores})`);
  }
  return { appCores, dbPoolSize, poolSizePerProcess: Math.floor(dbPoolSize / appCores) };
}

export interface DatabaseSettings {
  readonly host: string;
  readonly port: number;
  readonly name: string;
  readonly user: string;
  readonly password: string;
}

export function databaseFromEnv(env: Env = process.env): DatabaseSettings {
  return {
    host: env.DB_HOST || '127.0.0.1',
    port: Number(env.DB_PORT || 3306),
    name: env.DB_NAME || 'tfbench',
    user: env.DB_USER || 'tfbench',
    password: env.DB_PASSWORD || 'tfbench',
  };
}

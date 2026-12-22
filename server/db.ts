import pg from 'pg';
import { env } from './env.js';

// Keep dates (without a time) as plain YYYY-MM-DD strings.
pg.types.setTypeParser(1082, (v) => v);

let pool: pg.Pool | undefined;

export function db(): pg.Pool {
  if (!pool) {
    pool = new pg.Pool({ connectionString: env.databaseUrl, max: 5, idleTimeoutMillis: 5000 });
    // Neon drops idle connections when it sleeps; the pool simply opens a new one.
    pool.on('error', (e) => console.warn('Idle database connection closed:', e.message));
  }
  return pool;
}

type Queryable = Pick<pg.PoolClient, 'query'>;

export async function rows<T = any>(sql: string, params: unknown[] = [], on: Queryable = db()): Promise<T[]> {
  return (await on.query(sql, params)).rows as T[];
}

export async function one<T = any>(sql: string, params: unknown[] = [], on: Queryable = db()): Promise<T | undefined> {
  return (await rows<T>(sql, params, on))[0];
}

export async function transaction<T>(work: (client: pg.PoolClient) => Promise<T>): Promise<T> {
  const client = await db().connect();
  try {
    await client.query('begin');
    const result = await work(client);
    await client.query('commit');
    return result;
  } catch (e) {
    await client.query('rollback').catch(() => {});
    throw e;
  } finally {
    client.release();
  }
}

import { readdir, readFile } from 'node:fs/promises';
import pg from 'pg';

/** Applies any SQL files in ./migrations that this database has not run yet. */
export async function migrate(url: string) {
  const client = new pg.Client({ connectionString: url });
  await client.connect();
  try {
    await client.query('select pg_advisory_lock(7272)');
    await client.query('create table if not exists migrations (name text primary key, applied_at timestamptz not null default now())');
    const dir = new URL('./migrations/', import.meta.url);
    for (const name of (await readdir(dir)).filter((f) => f.endsWith('.sql')).sort()) {
      if ((await client.query('select 1 from migrations where name = $1', [name])).rowCount) continue;
      await client.query('begin');
      try {
        await client.query(await readFile(new URL(name, dir), 'utf8'));
        await client.query('insert into migrations (name) values ($1)', [name]);
        await client.query('commit');
        console.log(`Applied ${name}`);
      } catch (e) {
        await client.query('rollback');
        throw e;
      }
    }
  } finally {
    await client.end();
  }
}

if (process.argv[1]?.endsWith('migrate.ts')) {
  if (!process.env.DATABASE_URL) throw new Error('DATABASE_URL is not set');
  // The lock above needs a direct connection. Neon's direct address is its pooled one without "-pooler".
  const url = process.env.DATABASE_URL.replace('-pooler.', '.');
  await migrate(url);
  console.log('Database is up to date');
}

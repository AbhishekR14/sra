import { createHash, createHmac, randomBytes, randomInt, scrypt, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';
import { HTTPException } from 'hono/http-exception';
import { db, one } from './db.js';
import { env } from './env.js';

const scryptAsync = promisify(scrypt) as (p: Buffer, s: Buffer, n: number) => Promise<Buffer>;

// A 6-digit PIN is easy to guess offline, so the hash also depends on a secret
// that is not stored in the database.
const pepper = (pin: string) => createHmac('sha256', env.appSecret).update(pin).digest();

export async function hashPin(pin: string): Promise<string> {
  const salt = randomBytes(16);
  return `${salt.toString('hex')}:${(await scryptAsync(pepper(pin), salt, 32)).toString('hex')}`;
}

export async function checkPin(pin: string, stored: string | null | undefined): Promise<boolean> {
  // Do the same work for unknown numbers so timing does not reveal who is a member.
  const [salt, hash] = (stored ?? `${'00'.repeat(16)}:${'00'.repeat(32)}`).split(':');
  const actual = await scryptAsync(pepper(pin), Buffer.from(salt, 'hex'), 32);
  return timingSafeEqual(actual, Buffer.from(hash, 'hex')) && !!stored;
}

export function isWeakPin(pin: string): boolean {
  const steps = new Set([...pin].slice(1).map((d, i) => Number(d) - Number(pin[i])));
  return steps.size === 1 && [0, 1, -1].includes([...steps][0]);
}

export function randomPin(): string {
  for (;;) {
    const pin = String(randomInt(0, 1_000_000)).padStart(6, '0');
    if (!isWeakPin(pin)) return pin;
  }
}

export const newToken = () => randomBytes(32).toString('base64url');
export const hashToken = (t: string) => createHash('sha256').update(t).digest('hex');

export function safeEqual(a: string, b: string): boolean {
  return timingSafeEqual(createHash('sha256').update(a).digest(), createHash('sha256').update(b).digest());
}

/** Counts an attempt and refuses once `max` is passed within `minutes`. */
export async function limit(key: string, max: number, minutes: number) {
  const row = await one<{ count: number; wait: number }>(
    `insert into rate_limits (key, count, reset_at) values ($1, 1, now() + $2 * interval '1 minute')
     on conflict (key) do update set
       count = case when rate_limits.reset_at < now() then 1 else rate_limits.count + 1 end,
       reset_at = case when rate_limits.reset_at < now() then excluded.reset_at else rate_limits.reset_at end
     returning count, ceil(extract(epoch from reset_at - now()) / 60)::int as wait`,
    [key, minutes],
  );
  if (row!.count > max) {
    throw new HTTPException(429, { message: `Too many attempts. Try again in ${row!.wait} minutes.` });
  }
}

export const clearLimit = (key: string) => db().query('delete from rate_limits where key = $1', [key]);

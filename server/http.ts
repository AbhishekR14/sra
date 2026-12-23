import type { Context, MiddlewareHandler } from 'hono';
import { HTTPException } from 'hono/http-exception';
import type { z } from 'zod';
import { db, one } from './db.js';
import { hashToken } from './security.js';

export type Role = 'member' | 'admin' | 'main_admin';
/** For someone still waiting for approval, `id` is their registration and `pending` is true. */
export interface Me { id: string; name: string; role: Role; pending: boolean }
export type App = { Variables: { me: Me; tokenHash: string } };

export function fail(status: 400 | 401 | 403 | 404 | 409, message: string): never {
  throw new HTTPException(status, { message });
}

export async function body<S extends z.ZodType>(c: Context, schema: S): Promise<z.output<S>> {
  const parsed = schema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) fail(400, parsed.error.issues[0]?.message ?? 'Invalid request');
  return parsed.data;
}

const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function idParam(c: Context, key = 'id'): string {
  const v = c.req.param(key) ?? '';
  if (!UUID.test(v)) fail(404, 'Not found');
  return v;
}

// All that someone waiting for approval may change: their own profile, session and notifications.
const OPEN_TO_PENDING = /^\/api\/(me|me\/pin|logout|family|family\/[^/]+|devices|devices\/remove|browsers|browsers\/remove)$/;

export const signedIn: MiddlewareHandler<App> = async (c, next) => {
  const token = c.req.header('authorization')?.match(/^Bearer (.+)$/)?.[1];
  if (!token) fail(401, 'Please log in');
  const tokenHash = hashToken(token);
  const me = await one<Me>(
    `select coalesce(m.id, r.id) as id, coalesce(m.name, r.name) as name, coalesce(m.role, 'member') as role,
            r.id is not null as pending
     from sessions s
     left join members m on m.id = s.member_id and m.status = 'active'
     left join registrations r on r.id = s.registration_id
     where s.token_hash = $1 and (m.id is not null or r.id is not null)`,
    [tokenHash],
  );
  if (!me) fail(401, 'Please log in again');
  if (me.pending && c.req.method !== 'GET' && !OPEN_TO_PENDING.test(c.req.path)) {
    fail(403, 'You can do this after an admin approves you');
  }
  c.set('me', me);
  c.set('tokenHash', tokenHash);
  await next();
};

export const isAdmin = (me: Me) => me.role !== 'member';
export const isMainAdmin = (me: Me) => me.role === 'main_admin';

/** For what members share with each other, which is not shown to someone still waiting. */
export const approvedOnly: MiddlewareHandler<App> = async (c, next) => {
  if (c.get('me').pending) fail(403, 'You can do this after an admin approves you');
  await next();
};

export const adminOnly: MiddlewareHandler<App> = async (c, next) => {
  if (!isAdmin(c.get('me'))) fail(403, 'Only admins can do this');
  await next();
};

export const mainAdminOnly: MiddlewareHandler<App> = async (c, next) => {
  if (c.get('me').role !== 'main_admin') fail(403, 'Only a main admin can do this');
  await next();
};

/** Admins must not learn who the main admins are, so whatever only a main admin can do is logged with `mainOnly`. */
export const log = (me: Me, action: string, on: Pick<ReturnType<typeof db>, 'query'> = db(), mainOnly = false) =>
  on.query('insert into activity_log (actor_id, action, main_only) values ($1, $2, $3)', [me.id, action, mainOnly]);

export function clientIp(c: Context): string {
  return c.req.header('x-real-ip') ?? c.req.header('x-forwarded-for')?.split(',')[0].trim() ?? 'local';
}

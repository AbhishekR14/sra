import type { Context } from 'hono';
import { z } from 'zod';
import { db, rows } from '../db.js';
import { type App, body } from '../http.js';
import { limit } from '../security.js';

/** Saves what a member wrote about an event, or about the association in general when `eventId` is null. */
export async function saveFeedback(c: Context<App>, eventId: string | null) {
  const me = c.get('me');
  await limit(`feedback:${me.id}`, 20, 60);
  const input = await body(c, z.object({
    kind: z.enum(['feedback', 'complaint']),
    message: z.string().trim().min(3, 'Please write a little more').max(2000, 'Message is too long'),
  }));
  await db().query('insert into feedback (event_id, member_id, kind, message) values ($1, $2, $3, $4)',
    [eventId, me.id, input.kind, input.message]);
}

/** For admins only. */
export const listFeedback = (eventId?: string) => rows(
  `select f.id, f.kind, f.message, f.created_at, f.event_id, e.name as event_name, f.member_id, m.name, m.phone, m.photo_version
   from feedback f join members m on m.id = f.member_id left join events e on e.id = f.event_id
   where $1::uuid is null or f.event_id = $1 order by f.created_at desc limit 500`,
  [eventId ?? null]);

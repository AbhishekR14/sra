import { Hono } from 'hono';
import { z } from 'zod';
import { db, one, rows, transaction } from '../db.js';
import { env } from '../env.js';
import { type App, type Me, adminOnly, body, fail, idParam, isAdmin, isMainAdmin, log, signedIn } from '../http.js';
import * as rules from '../rules.js';
import { listFeedback, saveFeedback } from './feedback.js';
import { limit, newToken, safeEqual } from '../security.js';

const MINUTE = 60_000;
/** Up to a week before the start or after the end. The first app versions do not send it, which changes nothing. */
const minutes = z.number().int().min(-10_080).max(10_080).optional();

const eventInput = z.object({
  name: z.string().trim().min(2, 'Enter the event name').max(120),
  description: z.string().trim().max(2000).default(''),
  venue: z.string().trim().max(200).default(''),
  startsAt: z.iso.datetime({ offset: true }),
  endsAt: z.iso.datetime({ offset: true }),
  lat: z.number().min(-90).max(90).nullable().default(null),
  lng: z.number().min(-180).max(180).nullable().default(null),
  radiusM: z.number().int().min(30).max(rules.MAX_DISTANCE, 'The distance can be at most 200 metres').default(50),
  remind: z.boolean().default(true),
  cancelled: z.boolean().default(false),
  checkinBeforeMin: minutes,
  checkinAfterMin: minutes,
}).refine((e) => Date.parse(e.endsAt) > Date.parse(e.startsAt), 'The event must end after it starts')
  .refine((e) => Date.parse(e.endsAt) + (e.checkinAfterMin ?? 60) * MINUTE > Date.parse(e.startsAt) - (e.checkinBeforeMin ?? 60) * MINUTE,
    'Attendance must close after it opens')
  .refine((e) => (e.lat === null) === (e.lng === null), 'Location is incomplete');

const columns = (e: z.output<typeof eventInput>) =>
  [e.name, e.description, e.venue, e.startsAt, e.endsAt, e.lat, e.lng, e.radiusM, e.remind, e.cancelled,
    e.checkinBeforeMin ?? null, e.checkinAfterMin ?? null];

/** Events as the given person may see them: check-in codes and totals are for admins only. */
function listEvents(me: Me, id?: string) {
  const admin = isAdmin(me);
  return rows(
    `select e.id, e.name, e.description, e.venue, e.starts_at, e.ends_at, e.lat, e.lng, e.radius_m, e.remind, e.cancelled,
       e.checkin_before_min, e.checkin_after_min,
       case when a.member_id is null then null
         else json_build_object('guests', a.guests, 'guest_names', a.guest_names, 'family_ids', a.family_ids, 'marked_at', a.marked_at) end as my_attendance,
       case when r.member_id is null then null
         else json_build_object('coming', r.coming, 'guests', r.guests, 'guest_names', r.guest_names, 'family_ids', r.family_ids) end as my_rsvp
       ${admin ? `, e.checkin_code,
         (select count(*)::int from attendance x where x.event_id = e.id) as present_members,
         (select coalesce(sum(guests), 0)::int from attendance x where x.event_id = e.id) as present_guests,
         (select count(*)::int from rsvps x where x.event_id = e.id and coming) as coming_members,
         (select coalesce(sum(guests), 0)::int from rsvps x where x.event_id = e.id and coming) as coming_guests` : ''}
     from events e
     left join attendance a on a.event_id = e.id and a.member_id = $1
     left join rsvps r on r.event_id = e.id and r.member_id = $1
     where $2::uuid is null or e.id = $2
     order by e.starts_at desc`,
    [me.id, id ?? null]);
}

async function show(me: Me, id: string) {
  const [e] = await listEvents(me, id);
  if (!e) fail(404, 'Event not found');
  return e;
}

const SAVE_ATTENDANCE =
  `insert into attendance (event_id, member_id, guests, guest_names, family_ids, method, marked_by)
   values ($1, $2, $3, $4, $5, $6, $7)
   on conflict (event_id, member_id) do update set
     guests = excluded.guests, guest_names = excluded.guest_names, family_ids = excluded.family_ids`;

async function checkFamily(memberId: string, ids: string[]) {
  if (!ids.length) return;
  const found = await rows('select 1 from family_members where member_id = $1 and id = any($2::uuid[])', [memberId, ids]);
  if (found.length !== ids.length) fail(400, 'The family list has changed. Refresh and try again.');
}

export const events = new Hono<App>()
  .use('/events', signedIn)
  .use('/events/*', signedIn)

  .get('/events', async (c) => c.json(await listEvents(c.get('me'))))
  .get('/events/:id', async (c) => c.json(await show(c.get('me'), idParam(c))))

  .post('/events', adminOnly, async (c) => {
    const input = await body(c, eventInput);
    const e = await one<{ id: string }>(
      `insert into events (name, description, venue, starts_at, ends_at, lat, lng, radius_m, remind, cancelled,
         checkin_before_min, checkin_after_min, checkin_code, created_by)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, coalesce($11, 60), coalesce($12, 60), $13, $14) returning id`,
      [...columns(input), newToken().slice(0, 16), c.get('me').id]);
    await log(c.get('me'), `Created event ${input.name}`);
    return c.json(await show(c.get('me'), e!.id));
  })

  .put('/events/:id', adminOnly, async (c) => {
    const id = idParam(c);
    const input = await body(c, eventInput);
    const done = await db().query(
      `update events set name = $1, description = $2, venue = $3, starts_at = $4, ends_at = $5, lat = $6, lng = $7,
         radius_m = $8, remind = $9, cancelled = $10,
         checkin_before_min = coalesce($11, checkin_before_min), checkin_after_min = coalesce($12, checkin_after_min) where id = $13`,
      [...columns(input), id]);
    if (!done.rowCount) fail(404, 'Event not found');
    await log(c.get('me'), `${input.cancelled ? 'Cancelled' : 'Edited'} event ${input.name}`);
    return c.json(await show(c.get('me'), id));
  })

  .delete('/events/:id', adminOnly, async (c) => {
    const id = idParam(c);
    const me = c.get('me');
    await transaction(async (t) => {
      // The lock keeps anyone from checking in or sending feedback meanwhile.
      const e = (await t.query('select name from events where id = $1 for update', [id])).rows[0];
      if (!e) fail(404, 'Event not found');
      const used = !!(await t.query(
        'select 1 from attendance where event_id = $1 union all select 1 from feedback where event_id = $1 limit 1', [id])).rowCount;
      if (used && !isMainAdmin(me)) {
        fail(409, 'This event has attendance or feedback, so it cannot be deleted. Cancel it instead.');
      }
      if (used) {
        await t.query('delete from attendance where event_id = $1', [id]);
        await t.query('delete from feedback where event_id = $1', [id]);
      }
      await t.query('delete from events where id = $1', [id]);
      await log(me, `Deleted event ${e.name}${used ? ' with its attendance and feedback' : ''}`, t, used);
    });
    return c.json({ ok: true });
  })

  .put('/events/:id/rsvp', async (c) => {
    const id = idParam(c);
    const input = await body(c, z.object({ coming: z.boolean() }).and(rules.guests));
    const e = await show(c.get('me'), id);
    if (e.cancelled) fail(400, 'This event was cancelled');
    if (e.ends_at.getTime() < Date.now()) fail(400, 'This event is over');
    await checkFamily(c.get('me').id, input.familyIds);
    await db().query(
      `insert into rsvps (event_id, member_id, coming, guests, guest_names, family_ids) values ($1, $2, $3, $4, $5, $6)
       on conflict (event_id, member_id) do update set
         coming = excluded.coming, guests = excluded.guests, guest_names = excluded.guest_names,
         family_ids = excluded.family_ids, updated_at = now()`,
      [id, c.get('me').id, input.coming, input.coming ? input.guests : 0, input.coming ? input.guestNames : [],
        input.coming ? input.familyIds : []]);
    return c.json(await show(c.get('me'), id));
  })

  .post('/events/:id/checkin', async (c) => {
    const id = idParam(c);
    const me = c.get('me');
    await limit(`checkin:${me.id}`, 30, 15);
    const input = await body(c, z.object({
      code: z.string(), lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180),
      accuracy: z.number().min(0), mocked: z.boolean().default(false),
    }).and(rules.guests));
    const e = await one(
      `select checkin_code, lat, lng, radius_m, cancelled, starts_at - checkin_before_min * interval '1 minute' as opens_at,
         ends_at + checkin_after_min * interval '1 minute' as closes_at from events where id = $1`, [id]);
    if (!e || !safeEqual(input.code, e.checkin_code)) fail(400, 'This QR code is not valid');
    if (e.cancelled) fail(400, 'This event was cancelled');
    if (e.lat === null) fail(400, 'QR check-in is not set up for this event. Please ask an admin to mark you present.');
    if (Date.now() < e.opens_at.getTime()) {
      const when = e.opens_at.toLocaleString('en-GB',
        { timeZone: env.timeZone, day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true });
      fail(400, `Attendance opens on ${when}`);
    }
    if (Date.now() > e.closes_at.getTime()) fail(400, 'Check-in for this event has closed');
    if (input.mocked) fail(403, 'Turn off the fake location app on your phone and try again');
    if (input.accuracy > 100) fail(400, 'Your phone could not find its exact location. Turn on precise location, step outside and try again.');
    // Phone GPS is often a few dozen metres off, so allow for that, within reason.
    const away = rules.distanceMetres(e.lat, e.lng, input.lat, input.lng);
    if (away > Math.min(e.radius_m + Math.min(input.accuracy, 50), rules.MAX_DISTANCE)) {
      const text = away >= 1000 ? `${(away / 1000).toFixed(1)} km` : `${Math.round(away)} metres`;
      fail(403, `You are about ${text} from the venue. You can check in only at the venue.`);
    }
    await checkFamily(me.id, input.familyIds);
    await db().query(SAVE_ATTENDANCE, [id, me.id, input.guests, input.guestNames, input.familyIds, 'qr', me.id]);
    return c.json(await show(me, id));
  })

  .get('/events/:id/attendance', adminOnly, async (c) => {
    const id = idParam(c);
    const [attendance, rsvps] = await Promise.all([
      rows(`select member_id, guests, guest_names, family_ids, method, marked_at from attendance where event_id = $1`, [id]),
      rows(`select member_id, coming, guests, guest_names, family_ids from rsvps where event_id = $1`, [id]),
    ]);
    return c.json({ attendance, rsvps });
  })

  .put('/events/:id/attendance/:memberId', adminOnly, async (c) => {
    const input = await body(c, rules.guests);
    const [id, memberId] = [idParam(c), idParam(c, 'memberId')];
    await checkFamily(memberId, input.familyIds);
    await db().query(SAVE_ATTENDANCE, [id, memberId, input.guests, input.guestNames, input.familyIds, 'admin', c.get('me').id])
      .catch((e) => {
        if (e.code === '23503') fail(404, 'Event or member not found');
        throw e;
      });
    return c.json({ ok: true });
  })

  .delete('/events/:id/attendance/:memberId', adminOnly, async (c) => {
    const removed = await one(
      `delete from attendance a using members m, events e
       where a.event_id = $1 and a.member_id = $2 and m.id = a.member_id and e.id = a.event_id
       returning m.name as member, e.name as event`, [idParam(c), idParam(c, 'memberId')]);
    if (removed) await log(c.get('me'), `Removed attendance of ${removed.member} at ${removed.event}`);
    return c.json({ ok: true });
  })

  .post('/events/:id/feedback', async (c) => {
    const e = await show(c.get('me'), idParam(c));
    await saveFeedback(c, e.id);
    return c.json({ ok: true });
  })

  .get('/events/:id/feedback', adminOnly, async (c) => c.json(await listFeedback(idParam(c))));

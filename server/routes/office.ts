import { Hono } from 'hono';
import { z } from 'zod';
import { db, one, rows } from '../db.js';
import { env } from '../env.js';
import { type App, adminOnly, body, fail, idParam, isMainAdmin, log, mainAdminOnly, signedIn } from '../http.js';
import { familyOf } from './family.js';
import { listFeedback, saveFeedback } from './feedback.js';
import { push } from '../push.js';
import { safeEqual } from '../security.js';

interface Came { event_id: string; member_id: string; guests: number; guest_names: string[]; family_ids: string[] }

const NOTICE = 'id, title, body, event_id, created_at';
const noticeInput = z.object({
  title: z.string().trim().min(2, 'Enter a title').max(100),
  body: z.string().trim().min(2, 'Enter a message').max(1000),
});

/** The kinds of activity to filter by, recognised by how the entry starts. */
const KINDS: Record<string, string> = {
  members: '^(Added member|Edited member|Imported|Marked|Reset PIN of|(Added|Edited|Removed) family member) ?',
  requests: '^(Approved|Rejected) (registration of|tag) ',
  events: '^(Created|Edited|Cancelled|Deleted) event ',
  attendance: '^Removed attendance ',
  notices: '^(Sent|Edited|Deleted) notification ',
  feedback: '^Deleted (feedback|complaint) from ',
  rights: '^(Changed |Proposed |(Withdrew|Rejected) the proposal of )',
};

/** Sends one reminder the day before and one on the day of each event. Safe to run repeatedly. */
export async function sendReminders(): Promise<number> {
  const due = await rows<{ id: string; name: string; venue: string; days: number; time: string }>(
    `select id, name, venue, (starts_at at time zone $1)::date - (now() at time zone $1)::date as days,
            trim(to_char(starts_at at time zone $1, 'FMHH12:MI AM')) as time
     from events
     where remind and not cancelled and starts_at > now()
       and (starts_at at time zone $1)::date - (now() at time zone $1)::date in (0, 1)`,
    [env.timeZone]);
  let sent = 0;
  for (const e of due) {
    const title = `${e.days ? 'Tomorrow' : 'Today'}: ${e.name}`;
    const text = `${e.time}${e.venue ? ` at ${e.venue}` : ''}`;
    const isNew = await one(
      `insert into notices (title, body, event_id, reminder_key) values ($1, $2, $3, $4)
       on conflict (reminder_key) do nothing returning id`,
      [title, text, e.id, `${e.id}:${e.days}`]);
    if (isNew) {
      await push('everyone', { title, text, eventId: e.id });
      sent++;
    }
  }
  return sent;
}

export const office = new Hono<App>()
  .get('/notices', signedIn, async (c) =>
    c.json(await rows(`select ${NOTICE} from notices order by created_at desc limit 100`)))

  .post('/notices', signedIn, adminOnly, async (c) => {
    const input = await body(c, noticeInput.extend({ eventId: z.uuid().nullable().default(null) }));
    const notice = await one(
      `insert into notices (title, body, event_id, created_by) values ($1, $2, $3, $4) returning ${NOTICE}`,
      [input.title, input.body, input.eventId, c.get('me').id]);
    await log(c.get('me'), `Sent notification "${input.title}"`);
    const sent = await push('everyone', { title: input.title, text: input.body, eventId: input.eventId });
    return c.json({ notice, ...sent, pushReady: !!env.firebaseServiceAccount });
  })

  // Corrects a notice in the list. Phones are not notified a second time.
  .put('/notices/:id', signedIn, adminOnly, async (c) => {
    const input = await body(c, noticeInput);
    const notice = await one(`update notices set title = $2, body = $3 where id = $1 returning ${NOTICE}`,
      [idParam(c), input.title, input.body]);
    if (!notice) fail(404, 'Notice not found');
    await log(c.get('me'), `Edited notification "${input.title}"`);
    return c.json(notice);
  })

  .delete('/notices/:id', signedIn, adminOnly, async (c) => {
    const notice = await one('delete from notices where id = $1 returning title', [idParam(c)]);
    if (!notice) fail(404, 'Notice not found');
    await log(c.get('me'), `Deleted notification "${notice.title}"`);
    return c.json({ ok: true });
  })

  .post('/feedback', signedIn, async (c) => {
    await saveFeedback(c, null);
    return c.json({ ok: true });
  })

  // Everything members sent, about events and in general.
  .get('/feedback', signedIn, adminOnly, async (c) => c.json(await listFeedback()))

  .delete('/feedback/:id', signedIn, mainAdminOnly, async (c) => {
    const f = await one(
      'delete from feedback f using members m where f.id = $1 and m.id = f.member_id returning f.kind, m.name', [idParam(c)]);
    if (!f) fail(404, 'This was already deleted');
    await log(c.get('me'), `Deleted ${f.kind} from ${f.name}`, db(), true);
    return c.json({ ok: true });
  })

  .get('/report', signedIn, adminOnly, async (c) => {
    const range = z.object({ from: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/), to: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/) })
      .safeParse(c.req.query());
    if (!range.success || range.data.from > range.data.to) fail(400, 'Choose a valid range of months');
    const events = await rows(
      `select e.id, e.name, e.venue, e.starts_at, (e.starts_at at time zone $3)::date as day,
         (select count(*)::int from attendance a where a.event_id = e.id) as members,
         (select coalesce(sum(guests), 0)::int from attendance a where a.event_id = e.id) as guests
       from events e
       where not e.cancelled and e.starts_at <= now()
         and (e.starts_at at time zone $3)::date >= ($1 || '-01')::date
         and (e.starts_at at time zone $3)::date < ($2 || '-01')::date + interval '1 month'
       order by e.starts_at`,
      [range.data.from, range.data.to, env.timeZone]);
    const attendance = await rows<Came>(
      'select event_id, member_id, guests, guest_names, family_ids from attendance where event_id = any($1::uuid[])', [events.map((e) => e.id)]);
    const people = await rows(`select id, name, phone, tag, status, joined_on, ${familyOf('member_id', 'members.id')} as family from members order by lower(name), id`);

    const byMember = new Map<string, Map<string, Came>>();
    for (const a of attendance) {
      if (!byMember.has(a.member_id)) byMember.set(a.member_id, new Map());
      byMember.get(a.member_id)!.set(a.event_id, a);
    }
    const members = people.flatMap((m) => {
      const attended = byMember.get(m.id) ?? new Map<string, Came>();
      if (m.status === 'left' && !attended.size) return [];
      // Events from before someone joined do not count against them.
      const held = events.filter((e) => !m.joined_on || e.day >= m.joined_on || attended.has(e.id)).length;
      return [{
        id: m.id, name: m.name, phone: m.phone, tag: m.tag, status: m.status,
        family: m.family,
        attended: Object.fromEntries([...attended].map(([id, a]) => [id, a.guests])),
        came: Object.fromEntries([...attended].map(([id, a]) => [id, { guest_names: a.guest_names, family_ids: a.family_ids }])),
        count: attended.size,
        held,
        guests: [...attended.values()].reduce((sum, a) => sum + a.guests, 0),
      }];
    });
    return c.json({ events, members });
  })

  // The newest 200 that match. Without filters this is the plain list that the first app versions show.
  .get('/activity', signedIn, adminOnly, async (c) => {
    const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((v) => !Number.isNaN(Date.parse(v))).optional();
    const f = z.object({
      q: z.string().max(100).default(''), kind: z.enum(Object.keys(KINDS) as [string, ...string[]]).optional(),
      actor: z.uuid().optional(), from: day, to: day,
    }).safeParse(c.req.query());
    if (!f.success) fail(400, 'Invalid request');
    const { q, kind, actor, from, to } = f.data;
    return c.json(await rows(
      `select l.id, l.action, l.created_at, m.name as actor from activity_log l left join members m on m.id = l.actor_id
       where ($1 or not l.main_only)
         and not exists (select 1 from unnest($2::text[]) w where position(w in lower(l.action || ' ' || coalesce(m.name, ''))) = 0)
         and ($3::text is null or l.action ~ $3)
         and ($4::uuid is null or l.actor_id = $4)
         and ($5::date is null or (l.created_at at time zone $7)::date >= $5)
         and ($6::date is null or (l.created_at at time zone $7)::date <= $6)
       order by l.id desc limit 200`,
      [isMainAdmin(c.get('me')), q.toLowerCase().split(/\s+/).filter(Boolean), kind ? KINDS[kind] : null,
        actor ?? null, from ?? null, to ?? null, env.timeZone]));
  })

  // Called once a day by the hosting provider's scheduler.
  .get('/cron/reminders', async (c) => {
    if (!env.cronSecret || !safeEqual(c.req.header('authorization') ?? '', `Bearer ${env.cronSecret}`)) fail(401, 'Not allowed');
    return c.json({ sent: await sendReminders() });
  });

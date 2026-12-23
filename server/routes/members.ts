import { Hono } from 'hono';
import { z } from 'zod';
import { db, one, rows, transaction } from '../db.js';
import { type App, type Me, adminOnly, approvedOnly, body, fail, idParam, isAdmin, isMainAdmin, log, mainAdminOnly, signedIn } from '../http.js';
import { push } from '../push.js';
import * as rules from '../rules.js';
import { familyOf } from './family.js';
import { hashPin, randomPin } from '../security.js';

/** What an admin may see of a member. Main admins look like any other admin, except to each other. */
const fields = (me: Me) => `id, name, phone, photo_version, tag, requested_tag, status, joined_on, pin_hash is not null as has_login,
  ${isMainAdmin(me) ? 'role, main_admin_requested_by'
    : `case role when 'main_admin' then 'admin' else role end as role, null as main_admin_requested_by`},
  ${familyOf('member_id', 'members.id')} as family`;

interface Target { id: string; name: string; role: string; status: string; tag: string | null; requested_tag: string | null }

/** Loads a member an admin wants to change. Only main admins may change other admins. */
async function target(me: Me, id: string): Promise<Target> {
  const m = await one<Target>('select id, name, role, status, tag, requested_tag from members where id = $1', [id]);
  if (!m) fail(404, 'Member not found');
  if (m.role !== 'member' && m.id !== me.id && !isMainAdmin(me)) {
    fail(403, 'Only a main admin can change another admin');
  }
  return m;
}

function duplicatePhone(e: unknown): never {
  if ((e as { code?: string }).code === '23505') fail(409, 'Another member already has this phone number');
  throw e;
}

const TAG_RULE = 'Only a main admin can set or change a tag';

const show = (me: Me, id: string) => one(`select ${fields(me)} from members where id = $1`, [id]);
/** Admins cannot change each other, so doing it gives a main admin away. */
const onlyMainCan = (me: Me, m: Target) => m.role !== 'member' && m.id !== me.id;
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((v) => !Number.isNaN(Date.parse(v)), 'Invalid date');
const optionalPhone = z.union([z.literal('').transform(() => null), z.null(), rules.phone]);

export const members = new Hono<App>()
  // Members see how to reach each other, and each other's family. Everything else about a person is for admins only,
  // also who the admins are. Everyone is sent as a member, because the 0.0.4 app needs a role.
  .get('/members', signedIn, approvedOnly, async (c) => c.json(await rows(isAdmin(c.get('me'))
    ? `select ${fields(c.get('me'))} from members order by lower(name), id`
    : `select id, name, phone, photo_version, tag, 'member' as role, ${familyOf('member_id', 'members.id', true)} as family from members where status = 'active' order by lower(name), id`)))

  .use('/members', signedIn, adminOnly)
  .use('/members/*', signedIn, adminOnly)
  .use('/registrations', signedIn, adminOnly)
  .use('/registrations/*', signedIn, adminOnly)

  .post('/members', async (c) => {
    const input = await body(c, z.object({
      name: rules.name, phone: optionalPhone.default(null), tag: rules.tag.default(null), joinedOn: date.nullable().default(null),
    }));
    if (input.tag && !isMainAdmin(c.get('me'))) fail(403, TAG_RULE);
    const m = await one<{ id: string }>(
      `insert into members (name, phone, tag, joined_on) values ($1, $2, $3, $4) returning id`,
      [input.name, input.phone, input.tag, input.joinedOn],
    ).catch(duplicatePhone);
    await log(c.get('me'), `Added member ${input.name}`, db(), !!input.tag);
    return c.json(await show(c.get('me'), m!.id));
  })

  // Rows that cannot be used are reported back instead of failing the whole import.
  .post('/members/import', async (c) => {
    const input = await body(c, z.object({
      rows: z.array(z.object({ name: z.string(), phone: z.string().default('') })).min(1).max(2000, 'At most 2000 rows at a time'),
    }));
    let added = 0;
    const skipped: { row: number; name: string; reason: string }[] = [];
    await transaction(async (t) => {
      for (const [i, r] of input.rows.entries()) {
        const skip = (reason: string) => skipped.push({ row: i + 1, name: r.name, reason });
        const name = rules.name.safeParse(r.name);
        const phone = r.phone.trim() ? rules.normalisePhone(r.phone) : null;
        if (!name.success) { skip(name.error.issues[0].message); continue; }
        if (r.phone.trim() && !phone) { skip(`Invalid phone number ${r.phone}`); continue; }
        const done = await t.query(
          'insert into members (name, phone) values ($1, $2) on conflict (phone) do nothing', [name.data, phone]);
        if (done.rowCount) added++;
        else skip('Phone number is already in the list');
      }
      await log(c.get('me'), `Imported ${added} members`, t);
    });
    return c.json({ added, skipped });
  })

  .patch('/members/:id', async (c) => {
    const me = c.get('me');
    const m = await target(me, idParam(c));
    const input = await body(c, z.object({
      name: rules.name, phone: optionalPhone, tag: rules.tag, joinedOn: date.nullable(), status: z.enum(['active', 'left']),
    }).partial());
    // The first app versions always send the tag, so only a real change is refused.
    if (input.tag !== undefined && input.tag !== m.tag && !isMainAdmin(me)) fail(403, TAG_RULE);
    if (input.status === 'left' && m.role !== 'member') {
      fail(400, 'Remove their admin rights first');
    }
    await transaction(async (t) => {
      const set = (column: string, value: unknown) =>
        t.query(`update members set ${column} = $2 where id = $1`, [m.id, value]);
      if (input.name !== undefined) await set('name', input.name);
      if (input.phone !== undefined) await set('phone', input.phone).catch(duplicatePhone);
      if (input.tag !== undefined) {
        await t.query('update members set tag = $2, requested_tag = nullif(requested_tag, $2) where id = $1', [m.id, input.tag]);
      }
      if (input.joinedOn !== undefined) await set('joined_on', input.joinedOn);
      if (input.status !== undefined) {
        await set('status', input.status);
        if (input.status === 'left') await set('main_admin_requested_by', null);
        if (input.status === 'left') {
          await t.query('delete from sessions where member_id = $1', [m.id]);
          await t.query('delete from devices where member_id = $1', [m.id]);
          await t.query('delete from browsers where member_id = $1', [m.id]);
        }
      }
      await log(me, input.status && input.status !== m.status
        ? `Marked ${m.name} as ${input.status === 'left' ? 'moved out' : 'active'}`
        : `Edited member ${input.name ?? m.name}`, t, onlyMainCan(me, m) || (input.tag !== undefined && input.tag !== m.tag));
    });
    return c.json(await show(me, m.id));
  })

  .post('/members/:id/tag', async (c) => {
    const me = c.get('me');
    const m = await target(me, idParam(c));
    const { approve } = await body(c, z.object({ approve: z.boolean() }));
    if (approve && m.id === me.id && !isMainAdmin(me)) fail(403, 'Another admin must approve your own tag');
    if (!m.requested_tag) fail(409, 'This request was already handled');
    // Matching on the requested tag means a request changed meanwhile is never approved unseen.
    await db().query(
      approve
        ? 'update members set tag = requested_tag, requested_tag = null where id = $1 and requested_tag = $2'
        : 'update members set requested_tag = null where id = $1 and requested_tag = $2',
      [m.id, m.requested_tag]);
    await log(me, `${approve ? 'Approved' : 'Rejected'} tag "${m.requested_tag}" for ${m.name}`, db(),
      onlyMainCan(me, m) || (approve && m.id === me.id));
    return c.json(await show(me, m.id));
  })

  .post('/members/:id/reset-pin', async (c) => {
    const me = c.get('me');
    const m = await target(me, idParam(c));
    if (m.status !== 'active') fail(400, 'This member has moved out');
    const pin = randomPin();
    await transaction(async (t) => {
      const r = await t.query(
        'update members set pin_hash = $2, must_change_pin = true where id = $1 and phone is not null returning phone',
        [m.id, await hashPin(pin)]);
      if (!r.rowCount) fail(400, 'Add a phone number for this member first');
      await t.query('delete from sessions where member_id = $1', [m.id]);
      await t.query('delete from rate_limits where key = $1', [`login:${r.rows[0].phone}`]);
      await log(me, `Reset PIN of ${m.name}`, t, onlyMainCan(me, m));
    });
    return c.json({ pin });
  })

  // A new main admin needs two main admins: one proposes, another sends the same change to approve.
  // Sending the person's current role withdraws or rejects a proposal.
  .put('/members/:id/role', mainAdminOnly, async (c) => {
    const id = idParam(c);
    const me = c.get('me');
    const { role } = await body(c, z.object({ role: z.enum(['member', 'admin', 'main_admin']) }));
    const proposed = await transaction(async (t) => {
      // Locking all main admins stops two of them removing each other at the same moment.
      const mains = await t.query(`select id from members where role = 'main_admin' order by id for update`);
      if (!mains.rows.some((m) => m.id === me.id)) fail(403, 'Only a main admin can do this');
      const m = (await t.query(
        'select name, role, status, pin_hash, main_admin_requested_by as proposer from members where id = $1 for update', [id])).rows[0];
      if (!m) fail(404, 'Member not found');
      if (role !== 'member' && (m.status !== 'active' || !m.pin_hash)) {
        fail(400, `${m.name} must register in the app before becoming an admin`);
      }
      if (role !== 'main_admin' && mains.rows.length === 1 && mains.rows[0].id === id) {
        fail(400, 'There must always be at least one main admin');
      }
      // The only main admin has nobody to ask.
      if (role === 'main_admin' && m.role !== role && mains.rows.length > 1 && (!m.proposer || m.proposer === me.id)) {
        await t.query('update members set main_admin_requested_by = $2 where id = $1', [id, me.id]);
        if (!m.proposer) await log(me, `Proposed ${m.name} as main admin`, t, true);
        return m.proposer ? null : m.name as string;
      }
      await t.query('update members set role = $2, main_admin_requested_by = null where id = $1', [id, role]);
      if (m.role === 'main_admin' && role !== m.role) {
        await t.query('update members set main_admin_requested_by = null where main_admin_requested_by = $1', [id]);
      }
      if (role !== m.role) await log(me, `Changed ${m.name} to ${role.replace('_', ' ')}`, t, true);
      else if (m.proposer) await log(me, `${m.proposer === me.id ? 'Withdrew' : 'Rejected'} the proposal of ${m.name} as main admin`, t, true);
      return null;
    });
    if (proposed) {
      await push('main admins', { title: 'Main admin approval needed', text: `${me.name} wants to make ${proposed} a main admin` });
    }
    return c.json(await show(me, id));
  })

  .get('/registrations', async (c) => c.json(await rows(
    `select r.id, r.name, r.phone, r.photo is not null as has_photo, r.photo_version, r.requested_tag,
            ${familyOf('registration_id', 'r.id')} as family, r.created_at,
            m.name as matches, m.status as matches_status
     from registrations r left join members m on m.phone = r.phone order by r.created_at`)))

  .post('/registrations/:id/approve', async (c) => {
    const { approveTag } = await body(c, z.object({ approveTag: z.boolean().default(false) }));
    const me = c.get('me');
    const memberId = await transaction(async (t) => {
      const r = (await t.query('select * from registrations where id = $1 for update', [idParam(c)])).rows[0];
      if (!r) fail(409, 'This request was already handled');
      // An entry the admins typed in earlier is taken over, keeping its attendance history.
      const saved = await t.query(
        `insert into members (name, phone, photo, photo_type, photo_version, pin_hash, tag, requested_tag)
         values ($1, $2, $3, $4, case when $3::bytea is null then 0 else 1 end, $5,
                 case when $7 then $6 end, case when $7 then null else $6 end)
         on conflict (phone) do update set
           name = excluded.name,
           photo = coalesce(excluded.photo, members.photo),
           photo_type = coalesce(excluded.photo_type, members.photo_type),
           photo_version = members.photo_version + excluded.photo_version,
           pin_hash = excluded.pin_hash,
           must_change_pin = false,
           tag = coalesce(excluded.tag, members.tag),
           requested_tag = nullif(excluded.requested_tag, members.tag),
           status = 'active'
         where members.pin_hash is null or members.status = 'left'
         returning id`,
        [r.name, r.phone, r.photo, r.photo_type, r.pin_hash, r.requested_tag, approveTag]);
      if (!saved.rowCount) fail(409, 'This number already belongs to a registered member');
      const id = saved.rows[0].id as string;
      // Whoever is logged in and waiting simply carries on as a member.
      await t.query('delete from sessions where member_id = $1', [id]);
      for (const table of ['sessions', 'devices', 'browsers']) {
        await t.query(`update ${table} set member_id = $1, registration_id = null where registration_id = $2`, [id, r.id]);
      }
      await t.query(
        `update family_members f set member_id = $1, registration_id = null where registration_id = $2 and not exists (
           select 1 from family_members x where x.member_id = $1 and not x.removed and lower(x.name) = lower(f.name))`,
        [id, r.id]);
      await t.query('delete from registrations where id = $1', [r.id]);
      await log(me, `Approved registration of ${r.name}`, t);
      return id;
    });
    return c.json(await show(me, memberId));
  })

  .post('/registrations/:id/reject', async (c) => {
    const r = await one('delete from registrations where id = $1 returning name', [idParam(c)]);
    if (!r) fail(409, 'This request was already handled');
    await log(c.get('me'), `Rejected registration of ${r.name}`);
    return c.json({ ok: true });
  });

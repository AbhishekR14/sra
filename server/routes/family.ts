import { Hono } from 'hono';
import { z } from 'zod';
import { db, one } from '../db.js';
import { type App, type Me, body, fail, idParam, isAdmin, log, signedIn } from '../http.js';
import * as rules from '../rules.js';

/** SQL for a person's family as a JSON list. Removed ones are included so past attendance can name them, unless `current`. */
export const familyOf = (column: 'member_id' | 'registration_id', owner: string, current = false) =>
  `(select coalesce(json_agg(json_build_object('id', f.id, 'name', f.name, 'relation', f.relation, 'removed', f.removed)
      order by f.created_at), '[]') from family_members f where f.${column} = ${owner}${current ? ' and not f.removed' : ''})`;

const relation = z.string().trim().max(40).transform((v) => v || null).nullable().default(null);

/** Loads a family member that this person may change: their own, or anyone's for an admin. */
async function editable(me: Me, id: string) {
  const f = await one<{ id: string; name: string; member_id: string | null; registration_id: string | null }>(
    'select id, name, member_id, registration_id from family_members where id = $1 and not removed', [id]);
  const own = f && (me.pending ? f.registration_id : f.member_id) === me.id;
  if (!f || !(own || (isAdmin(me) && f.member_id))) fail(404, 'Family member not found');
  return { ...f, own };
}

export const family = new Hono<App>()
  .use('/family', signedIn)
  .use('/family/*', signedIn)

  .post('/family', async (c) => {
    const me = c.get('me');
    const input = await body(c, z.object({ memberId: z.uuid().optional(), name: rules.name, relation }));
    const owner = input.memberId ?? me.id;
    if (owner !== me.id && !isAdmin(me)) fail(403, 'Only admins can do this');
    const column = me.pending ? 'registration_id' : 'member_id';
    if (!(await one(`select 1 from ${me.pending ? 'registrations' : 'members'} where id = $1`, [owner]))) fail(404, 'Member not found');
    const count = await one<{ n: number }>(
      `select count(*)::int as n from family_members where ${column} = $1 and not removed`, [owner]);
    if (count!.n >= 20) fail(400, 'At most 20 family members can be added');
    const added = await one(
      `insert into family_members (${column}, name, relation) values ($1, $2, $3) returning id, name, relation, removed`,
      [owner, input.name, input.relation]);
    if (owner !== me.id) await log(me, `Added family member ${input.name}`);
    return c.json(added);
  })

  .put('/family/:id', async (c) => {
    const me = c.get('me');
    const f = await editable(me, idParam(c));
    const input = await body(c, z.object({ name: rules.name, relation }));
    if (!f.own) await log(me, `Edited family member ${input.name}`);
    return c.json(await one(
      'update family_members set name = $2, relation = $3 where id = $1 returning id, name, relation, removed',
      [f.id, input.name, input.relation]));
  })

  .delete('/family/:id', async (c) => {
    const me = c.get('me');
    const f = await editable(me, idParam(c));
    await db().query('update family_members set removed = true where id = $1', [f.id]);
    if (!f.own) await log(me, `Removed family member ${f.name}`);
    return c.json({ ok: true });
  });

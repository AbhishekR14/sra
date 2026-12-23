import { Hono, type Context } from 'hono';
import { z } from 'zod';
import { db, one, transaction } from '../db.js';
import { env } from '../env.js';
import { type App, type Me, body, clientIp, fail, idParam, isAdmin, signedIn, adminOnly, approvedOnly } from '../http.js';
import * as rules from '../rules.js';
import { browserKey, isPushService, push } from '../push.js';
import { familyOf } from './family.js';
import { checkPin, clearLimit, hashPin, hashToken, isWeakPin, limit, newToken, safeEqual } from '../security.js';

const loadMe = (me: { id: string; pending: boolean }) => one(
  me.pending
    ? `select id, name, phone, photo_version, null as tag, requested_tag, 'member' as role, false as must_change_pin,
              null as joined_on, true as pending, ${familyOf('registration_id', 'registrations.id')} as family
       from registrations where id = $1`
    : `select id, name, phone, photo_version, tag, requested_tag, role, must_change_pin,
              joined_on, false as pending, ${familyOf('member_id', 'members.id')} as family
       from members where id = $1`,
  [me.id]);

/** The values for member_id and registration_id: one of them is always empty. */
const owner = (me: Me) => me.pending ? [null, me.id] : [me.id, null];

async function startSession(id: string, pending: boolean) {
  const token = newToken();
  await db().query(
    `insert into sessions (token_hash, ${pending ? 'registration_id' : 'member_id'}) values ($1, $2)`, [hashToken(token), id]);
  return { token, me: await loadMe({ id, pending }), ...(pending ? { pending } : {}) };
}

const hasMainAdmin = async () => !!(await one(`select 1 from members where role = 'main_admin'`));

function checkNewPin(pin: string) {
  if (isWeakPin(pin)) fail(400, 'That PIN is too easy to guess. Avoid 123456 or 111111.');
}

function sendPhoto(c: Context, row: { photo: Buffer | null; photo_type: string } | undefined) {
  if (!row?.photo) fail(404, 'No photo');
  return c.body(new Uint8Array(row.photo), 200, {
    'content-type': row.photo_type,
    'cache-control': 'private, max-age=31536000',
    'x-content-type-options': 'nosniff',
  });
}

let release: { version: string | null; checked: number } = { version: null, checked: 0 };
/** Version number of the newest APK on GitHub, looked up at most every 30 minutes. */
async function latestVersion(): Promise<string | null> {
  if (Date.now() - release.checked > 30 * 60_000) {
    release.checked = Date.now();
    try {
      const res = await fetch(`https://api.github.com/repos/${env.githubRepo}/releases/latest`, {
        headers: { 'user-agent': 'sra-server' },
        signal: AbortSignal.timeout(3000),
      });
      if (res.ok) release.version = ((await res.json()) as { tag_name: string }).tag_name.replace(/^v/, '');
    } catch {
      // Not important enough to hold up the app.
    }
  }
  return release.version;
}

export const account = new Hono<App>()
  .get('/config', async (c) => c.json({
    needsSetup: !!env.setupCode && !(await hasMainAdmin()),
    latestVersion: await latestVersion(),
    apkUrl: `https://github.com/${env.githubRepo}/releases/latest/download/sra.apk`,
  }))

  .post('/register', async (c) => {
    await limit(`register:${clientIp(c)}`, 30, 60);
    const input = await body(c, z.object({
      name: rules.name,
      phone: rules.phone,
      pin: rules.pin,
      photo: rules.photo.nullish(),
      tag: rules.tag.optional(),
      setupCode: z.string().optional(),
    }));
    checkNewPin(input.pin);
    const pinHash = await hashPin(input.pin);
    const values = [input.name, input.phone, input.photo?.data ?? null, input.photo?.type ?? null];

    if (input.setupCode) {
      if (!env.setupCode || !safeEqual(input.setupCode, env.setupCode)) fail(403, 'Wrong setup code');
      const id = await transaction(async (t) => {
        await t.query('lock table members in share row exclusive mode');
        if ((await t.query(`select 1 from members where role = 'main_admin'`)).rowCount) {
          fail(409, 'Setup is already done. Please register normally.');
        }
        const r = await t.query(
          `insert into members (name, phone, photo, photo_type, photo_version, tag, pin_hash, role)
           values ($1, $2, $3, $4, case when $3::bytea is null then 0 else 1 end, $5, $6, 'main_admin')
           returning id`,
          [...values, input.tag ?? null, pinHash],
        );
        // They may have registered normally before finding the setup code.
        await t.query('delete from registrations where phone = $1', [input.phone]);
        return r.rows[0].id as string;
      });
      return c.json(await startSession(id, false));
    }

    const existing = await one(
      `select 1 from members where phone = $1 and pin_hash is not null and status = 'active'`, [input.phone]);
    if (existing) fail(409, 'This number is already registered. Log in, or ask an admin to reset your PIN.');
    const added = await one<{ id: string }>(
      `insert into registrations (name, phone, photo, photo_type, photo_version, requested_tag, pin_hash)
       values ($1, $2, $3, $4, case when $3::bytea is null then 0 else 1 end, $5, $6) on conflict (phone) do nothing returning id`,
      [...values, input.tag ?? null, pinHash],
    );
    if (!added) fail(409, 'This number has already registered. Log in with your PIN.');
    await push('admins', { title: 'New registration', text: `${input.name} is waiting for approval` });
    return c.json(await startSession(added.id, true));
  })

  .post('/login', async (c) => {
    const { phone, pin } = await body(c, z.object({ phone: rules.phone, pin: rules.pin }));
    const ipKey = `login-ip:${clientIp(c)}`;
    const phoneKey = `login:${phone}`;
    // Counted before checking, so many guesses sent at once cannot slip through.
    await limit(phoneKey, 5, 15);
    await limit(ipKey, 100, 15);
    const member = await one<{ id: string; pin_hash: string }>(
      `select id, pin_hash from members where phone = $1 and status = 'active' and pin_hash is not null`, [phone]);
    const waiting = member ? undefined
      : await one<{ id: string; pin_hash: string }>('select id, pin_hash from registrations where phone = $1', [phone]);
    if (!(await checkPin(pin, member?.pin_hash ?? waiting?.pin_hash))) fail(401, 'Wrong phone number or PIN');
    await clearLimit(phoneKey);
    return c.json(member ? await startSession(member.id, false) : await startSession(waiting!.id, true));
  })

  .post('/logout', signedIn, async (c) => {
    const { device } = await body(c, z.object({ device: z.string().nullish() }));
    await db().query('delete from sessions where token_hash = $1', [c.get('tokenHash')]);
    if (device) {
      await db().query('delete from devices where token = $1 and coalesce(member_id, registration_id) = $2', [device, c.get('me').id]);
      await db().query('delete from browsers where endpoint = $1 and coalesce(member_id, registration_id) = $2', [device, c.get('me').id]);
    }
    return c.json({ ok: true });
  })

  .get('/me', signedIn, async (c) => c.json(await loadMe(c.get('me'))))

  .patch('/me', signedIn, async (c) => {
    const input = await body(c, z.object({
      name: rules.name.optional(),
      photo: rules.photo.optional(),
      requestedTag: rules.tag.optional(),
    }));
    const me = c.get('me');
    const { id } = me;
    const table = me.pending ? 'registrations' : 'members';
    if (input.name) await db().query(`update ${table} set name = $2 where id = $1`, [id, input.name]);
    if (input.photo) {
      await db().query(
        `update ${table} set photo = $2, photo_type = $3, photo_version = photo_version + 1 where id = $1`,
        [id, input.photo.data, input.photo.type]);
    }
    if (input.requestedTag !== undefined) {
      await db().query(
        `update ${table} set requested_tag = ${me.pending ? '$2' : 'nullif($2, tag)'} where id = $1`, [id, input.requestedTag]);
    }
    return c.json(await loadMe(me));
  })

  .post('/me/pin', signedIn, async (c) => {
    const { oldPin, newPin } = await body(c, z.object({ oldPin: rules.pin, newPin: rules.pin }));
    const { id, pending } = c.get('me');
    const table = pending ? 'registrations' : 'members';
    await limit(`pin:${id}`, 5, 15);
    checkNewPin(newPin);
    const row = await one<{ pin_hash: string }>(`select pin_hash from ${table} where id = $1`, [id]);
    if (!(await checkPin(oldPin, row?.pin_hash))) fail(400, 'Your current PIN is wrong');
    await db().query(
      `update ${table} set pin_hash = $2${pending ? '' : ', must_change_pin = false'} where id = $1`, [id, await hashPin(newPin)]);
    await db().query(`delete from sessions where ${pending ? 'registration_id' : 'member_id'} = $1 and token_hash <> $2`, [id, c.get('tokenHash')]);
    await clearLimit(`pin:${id}`);
    return c.json({ ok: true });
  })

  .get('/browsers/key', signedIn, async (c) => c.json({ key: await browserKey() }))

  .post('/browsers', signedIn, async (c) => {
    const input = await body(c, z.object({
      endpoint: z.string().max(2048).refine(isPushService, 'This browser is not supported'),
      p256dh: z.string().regex(/^[\w-]{87}=?$/), auth: z.string().regex(/^[\w-]{22}(==)?$/),
    }));
    await db().query(
      `insert into browsers (endpoint, p256dh, auth, member_id, registration_id) values ($1, $2, $3, $4, $5)
       on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth,
         member_id = excluded.member_id, registration_id = excluded.registration_id, updated_at = now()`,
      [input.endpoint, input.p256dh, input.auth, ...owner(c.get('me'))]);
    return c.json({ ok: true });
  })

  .post('/browsers/remove', signedIn, async (c) => {
    const { endpoint } = await body(c, z.object({ endpoint: z.string() }));
    await db().query('delete from browsers where endpoint = $1 and coalesce(member_id, registration_id) = $2', [endpoint, c.get('me').id]);
    return c.json({ ok: true });
  })

  .post('/devices', signedIn, async (c) => {
    const { token } = await body(c, z.object({ token: z.string().min(10).max(4096) }));
    await db().query(
      `insert into devices (token, member_id, registration_id) values ($1, $2, $3)
       on conflict (token) do update set
         member_id = excluded.member_id, registration_id = excluded.registration_id, updated_at = now()`,
      [token, ...owner(c.get('me'))]);
    return c.json({ ok: true });
  })

  .post('/devices/remove', signedIn, async (c) => {
    const { token } = await body(c, z.object({ token: z.string() }));
    await db().query('delete from devices where token = $1 and coalesce(member_id, registration_id) = $2', [token, c.get('me').id]);
    return c.json({ ok: true });
  })

  .get('/me/photo', signedIn, async (c) => {
    const { id, pending } = c.get('me');
    return sendPhoto(c, await one(`select photo, photo_type from ${pending ? 'registrations' : 'members'} where id = $1`, [id]));
  })

  .get('/members/:id/photo', signedIn, approvedOnly, async (c) => {
    const id = idParam(c);
    const all = isAdmin(c.get('me')) || id === c.get('me').id;
    return sendPhoto(c, await one(
      `select photo, photo_type from members where id = $1${all ? '' : ` and status = 'active'`}`, [id]));
  })

  .get('/registrations/:id/photo', signedIn, adminOnly, async (c) =>
    sendPhoto(c, await one('select photo, photo_type from registrations where id = $1', [idParam(c)])));

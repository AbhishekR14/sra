import { Hono, type Context } from 'hono';
import { z } from 'zod';
import { db, one, transaction } from '../db.js';
import { env } from '../env.js';
import { type App, body, clientIp, fail, idParam, isAdmin, signedIn, adminOnly } from '../http.js';
import * as rules from '../rules.js';
import { checkPin, clearLimit, hashPin, hashToken, isWeakPin, limit, newToken, safeEqual } from '../security.js';

export const ME = `id, name, phone, photo_version, tag, requested_tag, role, must_change_pin, joined_on`;

async function startSession(memberId: string) {
  const token = newToken();
  await db().query('insert into sessions (token_hash, member_id) values ($1, $2)', [hashToken(token), memberId]);
  return { token, me: await one(`select ${ME} from members where id = $1`, [memberId]) };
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
        return r.rows[0].id as string;
      });
      return c.json(await startSession(id));
    }

    const existing = await one(
      `select 1 from members where phone = $1 and pin_hash is not null and status = 'active'`, [input.phone]);
    if (existing) fail(409, 'This number is already registered. Log in, or ask an admin to reset your PIN.');
    const added = await one(
      `insert into registrations (name, phone, photo, photo_type, requested_tag, pin_hash)
       values ($1, $2, $3, $4, $5, $6) on conflict (phone) do nothing returning id`,
      [...values, input.tag ?? null, pinHash],
    );
    if (!added) fail(409, 'This number is already waiting for approval by an admin.');
    return c.json({ pending: true });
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
      : await one<{ pin_hash: string }>('select pin_hash from registrations where phone = $1', [phone]);
    if (!(await checkPin(pin, member?.pin_hash ?? waiting?.pin_hash))) fail(401, 'Wrong phone number or PIN');
    await clearLimit(phoneKey);
    if (!member) return c.json({ pending: true });
    return c.json(await startSession(member.id));
  })

  .post('/logout', signedIn, async (c) => {
    const { device } = await body(c, z.object({ device: z.string().nullish() }));
    await db().query('delete from sessions where token_hash = $1', [c.get('tokenHash')]);
    if (device) await db().query('delete from devices where token = $1 and member_id = $2', [device, c.get('me').id]);
    return c.json({ ok: true });
  })

  .get('/me', signedIn, async (c) => c.json(await one(`select ${ME} from members where id = $1`, [c.get('me').id])))

  .patch('/me', signedIn, async (c) => {
    const input = await body(c, z.object({
      name: rules.name.optional(),
      photo: rules.photo.optional(),
      requestedTag: rules.tag.optional(),
    }));
    const id = c.get('me').id;
    if (input.name) await db().query('update members set name = $2 where id = $1', [id, input.name]);
    if (input.photo) {
      await db().query(
        'update members set photo = $2, photo_type = $3, photo_version = photo_version + 1 where id = $1',
        [id, input.photo.data, input.photo.type]);
    }
    if (input.requestedTag !== undefined) {
      await db().query('update members set requested_tag = nullif($2, tag) where id = $1', [id, input.requestedTag]);
    }
    return c.json(await one(`select ${ME} from members where id = $1`, [id]));
  })

  .post('/me/pin', signedIn, async (c) => {
    const { oldPin, newPin } = await body(c, z.object({ oldPin: rules.pin, newPin: rules.pin }));
    const id = c.get('me').id;
    await limit(`pin:${id}`, 5, 15);
    checkNewPin(newPin);
    const row = await one<{ pin_hash: string }>('select pin_hash from members where id = $1', [id]);
    if (!(await checkPin(oldPin, row?.pin_hash))) fail(400, 'Your current PIN is wrong');
    await db().query('update members set pin_hash = $2, must_change_pin = false where id = $1', [id, await hashPin(newPin)]);
    await db().query('delete from sessions where member_id = $1 and token_hash <> $2', [id, c.get('tokenHash')]);
    await clearLimit(`pin:${id}`);
    return c.json({ ok: true });
  })

  .post('/devices', signedIn, async (c) => {
    const { token } = await body(c, z.object({ token: z.string().min(10).max(4096) }));
    await db().query(
      `insert into devices (token, member_id) values ($1, $2)
       on conflict (token) do update set member_id = excluded.member_id, updated_at = now()`,
      [token, c.get('me').id]);
    return c.json({ ok: true });
  })

  .get('/members/:id/photo', signedIn, async (c) => {
    const id = idParam(c);
    if (id !== c.get('me').id && !isAdmin(c.get('me'))) fail(403, 'Not allowed');
    return sendPhoto(c, await one('select photo, photo_type from members where id = $1', [id]));
  })

  .get('/registrations/:id/photo', signedIn, adminOnly, async (c) =>
    sendPhoto(c, await one('select photo, photo_type from registrations where id = $1', [idParam(c)])));

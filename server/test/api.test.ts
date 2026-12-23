import assert from 'node:assert/strict';
import { createDecipheriv, createECDH, createVerify, generateKeyPairSync, hkdfSync, randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';
import pg from 'pg';

// Runs only against a throwaway database, because every test wipes it.
const url = process.env.TEST_DATABASE_URL;
if (!url) throw new Error('Set TEST_DATABASE_URL to an empty test database');
process.env.DATABASE_URL = url;
process.env.APP_SECRET = 'test-secret';
process.env.SETUP_CODE = 'let-me-in';
process.env.CRON_SECRET = 'cron';
delete process.env.FIREBASE_SERVICE_ACCOUNT;

const { app } = await import('../app.js');
const { db } = await import('../db.js');
const { migrate } = await import('../migrate.js');
const rules = await import('../rules.js');

const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(50)]).toString('base64');
const HOUR = 3600_000;
const VENUE = { lat: 13.0705, lng: 77.5562 };

async function call(method: string, path: string, token?: string, data?: unknown) {
  const res = await app.request(`/api${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: data === undefined ? undefined : JSON.stringify(data),
  });
  const json = res.headers.get('content-type')?.includes('json') ? await res.json() : null;
  return { status: res.status, data: json as any };
}
async function ok(...args: Parameters<typeof call>) {
  const r = await call(...args);
  assert.equal(r.status, 200, `${args[0]} ${args[1]}: ${JSON.stringify(r.data)}`);
  return r.data;
}

let upgraded: any;
let main: { token: string; me: any };

async function join(name: string, phone: string, extra = {}) {
  await ok('POST', '/register', undefined, { name, phone, pin: '482913', ...extra });
  const reg = (await ok('GET', '/registrations', main.token)).find((r: any) => r.phone === rules.normalisePhone(phone));
  await ok('POST', `/registrations/${reg.id}/approve`, main.token, {});
  return ok('POST', '/login', undefined, { phone, pin: '482913' });
}
async function admin(name: string, phone: string) {
  const a = await join(name, phone);
  await ok('PUT', `/members/${a.me.id}/role`, main.token, { role: 'admin' });
  return a;
}
const event = (over = {}) => ok('POST', '/events', main.token, {
  name: 'Ugadi', venue: 'Park', ...VENUE,
  startsAt: new Date(Date.now() - HOUR).toISOString(), endsAt: new Date(Date.now() + HOUR).toISOString(), ...over,
});
const here = (e: any, over = {}) => ({ code: e.checkin_code, ...VENUE, accuracy: 10, guests: 0, ...over });

before(async () => {
  const c = new pg.Client({ connectionString: url });
  await c.connect();
  await c.query('drop schema public cascade; create schema public');
  // Start from the first release's tables with some data, like the live database.
  await c.query(await readFile(new URL('../migrations/001_init.sql', import.meta.url), 'utf8'));
  await c.query(`create table migrations (name text primary key, applied_at timestamptz not null default now());
    insert into migrations (name) values ('001_init.sql');
    insert into events (name, starts_at, ends_at, radius_m, checkin_code) values ('Old', now(), now() + interval '1 hour', 1000, 'x');
    insert into registrations (name, phone, photo, photo_type, pin_hash) values ('Old', '9000000099', 'x', 'image/png', 'x');
    insert into activity_log (action) values ('Created event Old'), ('Changed Old to main admin'), ('Approved registration of Old');
    with m as (insert into members (name) values ('Old') returning id) insert into sessions (token_hash, member_id) select 'old', id from m;`);
  await migrate(url);
  upgraded = (await c.query(`select (select radius_m from events) as radius, (select photo_version from registrations) as photo,
    (select count(*)::int from sessions where member_id is not null) as sessions,
    (select string_agg(action, ', ') from activity_log where main_only) as hidden`)).rows[0];
  await c.end();
  await migrate(url); // running it again must be harmless
});
beforeEach(async () => {
  await db().query('truncate members, registrations, events, activity_log, rate_limits cascade');
  main = await ok('POST', '/register', undefined, { name: 'President', phone: '9000000001', pin: '739154', setupCode: 'let-me-in' });
});
after(() => db().end());

test('upgrading keeps existing data', () => {
  assert.deepEqual(upgraded, { radius: 200, photo: 1, sessions: 1, hidden: 'Changed Old to main admin' });
});

test('setup code works once only', async () => {
  assert.equal(main.me.role, 'main_admin');
  assert.equal((await ok('GET', '/config')).needsSetup, false);
  const again = { name: 'Intruder', phone: '9000000002', pin: '739154' };
  assert.equal((await call('POST', '/register', undefined, { ...again, setupCode: 'let-me-in' })).status, 409);
  assert.equal((await call('POST', '/register', undefined, { ...again, setupCode: 'nope' })).status, 403);
});

test('nobody gets in before an admin approves', async () => {
  const input = { name: 'Asha Rao', phone: '+91 98765 43210', pin: '482913', photo: JPEG, tag: 'Treasurer' };
  const waiting = await ok('POST', '/register', undefined, input);
  assert.equal(waiting.me.pending, true);
  assert.equal((await call('POST', '/register', undefined, input)).status, 409);
  assert.equal((await ok('POST', '/login', undefined, { phone: '09876543210', pin: '482913' })).me.pending, true);
  const [reg] = await ok('GET', '/registrations', main.token);
  assert.equal(reg.phone, '9876543210');
  assert.equal(reg.has_photo, true);
  await ok('POST', `/registrations/${reg.id}/approve`, main.token, {});
  assert.equal((await call('POST', `/registrations/${reg.id}/approve`, main.token, {})).status, 409);
  const { me, token } = await ok('POST', '/login', undefined, { phone: '9876543210', pin: '482913' });
  assert.equal(me.role, 'member');
  assert.equal(me.tag, null);
  assert.equal(me.requested_tag, 'Treasurer');
  assert.equal((await call('GET', `/members/${me.id}/photo`, token)).status, 200);
  assert.equal((await call('POST', '/register', undefined, input)).status, 409);
  await ok('POST', `/members/${me.id}/tag`, main.token, { approve: true });
  assert.equal((await ok('GET', '/me', token)).tag, 'Treasurer');
  assert.equal((await ok('GET', '/me', token)).role, 'member');
});

test('waiting people can look and fill in their profile, but nothing else', async () => {
  const entry = await ok('POST', '/members', main.token, { name: 'Asha', phone: '9000000020' });
  await ok('POST', '/family', main.token, { memberId: entry.id, name: 'Meena' });
  const e = await event();
  const { token, me } = await ok('POST', '/register', undefined, { name: 'Asha Rao', phone: '9000000020', pin: '482913' });
  assert.deepEqual([me.pending, me.role, me.photo_version, me.family], [true, 'member', 0, []]);

  const [seen] = await ok('GET', '/events', token);
  assert.equal('checkin_code' in seen, false);
  await ok('GET', '/notices', token);
  assert.equal((await ok('PATCH', '/me', token, { photo: JPEG, name: 'Asha R', requestedTag: 'Treasurer' })).photo_version, 1);
  assert.equal((await call('GET', '/me/photo', token)).status, 200);
  const meena = await ok('POST', '/family', token, { name: 'meena', relation: 'Daughter' });
  await ok('PUT', `/family/${meena.id}`, token, { name: 'Meena', relation: 'Daughter' });
  await ok('POST', '/family', token, { name: 'Arjun' });
  await ok('POST', '/me/pin', token, { oldPin: '482913', newPin: '594827' });

  const calls: [string, string, unknown?][] = [
    ['PUT', `/events/${e.id}/rsvp`, { coming: true, guests: 0 }], ['POST', `/events/${e.id}/checkin`, here(e)],
    ['POST', `/events/${e.id}/feedback`, { kind: 'feedback', message: 'Hello' }],
    ['GET', '/members'], ['GET', '/registrations'], ['POST', '/notices', { title: 'Xx', body: 'Xx' }], ['GET', `/events/${e.id}/attendance`],
    ['GET', `/members/${main.me.id}/photo`], ['POST', '/events', {}], ['GET', '/report?from=2026-01&to=2026-12'],
    ['POST', `/registrations/${me.id}/approve`, {}], ['POST', '/family', { memberId: main.me.id, name: 'Xx' }],
  ];
  for (const [method, path, data] of calls) assert.equal((await call(method, path, token, data)).status, 403, `${method} ${path}`);

  const [reg] = await ok('GET', '/registrations', main.token);
  assert.deepEqual(reg.family.map((f: any) => f.name), ['Meena', 'Arjun']);
  await ok('POST', `/registrations/${reg.id}/approve`, main.token, {});
  const now = await ok('GET', '/me', token); // still logged in, now as the member
  assert.deepEqual([now.id, now.pending, now.name, now.photo_version], [entry.id, false, 'Asha R', 1]);
  assert.deepEqual(now.family.map((f: any) => f.name).sort(), ['Arjun', 'Meena']);
  await ok('PUT', `/events/${e.id}/rsvp`, token, { coming: true, guests: 0 });
});

test('a rejected registration is logged out', async () => {
  const { token, me } = await ok('POST', '/register', undefined, { name: 'Stranger', phone: '9000000021', pin: '482913' });
  await ok('POST', `/registrations/${me.id}/reject`, main.token);
  assert.equal((await call('GET', '/me', token)).status, 401);
});

test('family members in attendance and reports', async () => {
  const a = await join('Asha', '9000000022');
  const b = await join('Bala', '9000000023');
  const meena = await ok('POST', '/family', a.token, { name: 'Meena', relation: 'Daughter' });
  const e = await event();
  assert.equal((await call('POST', `/events/${e.id}/checkin`, b.token, here(e, { guests: 1, familyIds: [meena.id] }))).status, 400);
  assert.equal((await call('POST', `/events/${e.id}/checkin`, a.token, here(e, { guests: 0, familyIds: [meena.id] }))).status, 400);
  await ok('POST', `/events/${e.id}/checkin`, a.token, here(e, { guests: 3, familyIds: [meena.id], guestNames: ['Ravi'] }));
  assert.equal((await call('DELETE', `/family/${meena.id}`, b.token)).status, 404);
  assert.equal((await call('PUT', `/family/${meena.id}`, b.token, { name: 'Hacked' })).status, 404);
  await ok('DELETE', `/family/${meena.id}`, a.token);
  assert.equal((await call('DELETE', `/family/${meena.id}`, a.token)).status, 404);
  const year = new Date().getFullYear();
  const report = await ok('GET', `/report?from=${year - 1}-01&to=${year + 1}-12`, main.token);
  const row = report.members.find((m: any) => m.name === 'Asha');
  assert.deepEqual(row.came[e.id], { guest_names: ['Ravi'], family_ids: [meena.id] });
  assert.deepEqual([row.guests, row.family[0].name, row.family[0].removed], [3, 'Meena', true]);
});

test('registering takes over the entry an admin typed in', async () => {
  const entry = await ok('POST', '/members', main.token, { name: 'Ravi', phone: '9876500000' });
  const e = await event();
  await ok('PUT', `/events/${e.id}/attendance/${entry.id}`, main.token, { guests: 2 });
  const ravi = await join('Ravi Kumar', '9876500000');
  assert.equal(ravi.me.id, entry.id);
  assert.equal((await ok('GET', '/events', ravi.token))[0].my_attendance.guests, 2);
});

test('members cannot use admin features', async () => {
  const m = await join('Member', '9000000003');
  const e = await event();
  const calls: [string, string, unknown?][] = [
    ['POST', '/members', { name: 'Xx' }], ['POST', '/members/import', { rows: [{ name: 'Xx' }] }],
    ['PATCH', `/members/${m.me.id}`, { tag: 'President' }], ['PUT', `/members/${m.me.id}/role`, { role: 'admin' }],
    ['POST', `/members/${main.me.id}/reset-pin`],
    ['GET', '/registrations'], ['POST', '/events', {}], ['PUT', `/events/${e.id}`, {}], ['DELETE', `/events/${e.id}`],
    ['GET', `/events/${e.id}/attendance`], ['PUT', `/events/${e.id}/attendance/${m.me.id}`, { guests: 0 }],
    ['DELETE', `/events/${e.id}/attendance/${m.me.id}`], ['GET', `/events/${e.id}/feedback`],
    ['POST', '/notices', {}], ['GET', '/report?from=2026-01&to=2026-12'], ['GET', '/activity'],
  ];
  for (const [method, path, data] of calls) {
    assert.equal((await call(method, path, m.token, data)).status, 403, `${method} ${path}`);
    assert.equal((await call(method, path, undefined, data)).status, 401, `${method} ${path} without login`);
  }
  const [seen] = await ok('GET', '/events', m.token);
  assert.equal('checkin_code' in seen || 'present_members' in seen, false);
});

test('only a main admin can control other admins', async () => {
  const a = await admin('Secretary', '9000000004');
  const b = await admin('Treasurer', '9000000005');
  const m = await join('Member', '9000000006');
  assert.equal((await call('PUT', `/members/${m.me.id}/role`, a.token, { role: 'admin' })).status, 403);
  assert.equal((await call('POST', `/members/${b.me.id}/reset-pin`, a.token)).status, 403);
  assert.equal((await call('PATCH', `/members/${main.me.id}`, a.token, { phone: '9111111111' })).status, 403);
  await ok('PATCH', `/members/${m.me.id}`, a.token, { name: 'New name' });
  assert.equal((await call('PUT', `/members/${main.me.id}/role`, main.token, { role: 'member' })).status, 400);
  assert.equal((await call('PATCH', `/members/${b.me.id}`, main.token, { status: 'left' })).status, 400);
  const typed = await ok('POST', '/members', main.token, { name: 'No login' });
  assert.equal((await call('PUT', `/members/${typed.id}/role`, main.token, { role: 'admin' })).status, 400);
  await ok('PUT', `/members/${b.me.id}/role`, main.token, { role: 'main_admin' });
  await ok('PUT', `/members/${main.me.id}/role`, b.token, { role: 'member' });
});

test('PIN guessing is locked, and an admin can reset the PIN', async () => {
  const m = await join('Member', '9000000007');
  const guess = (pin: string) => call('POST', '/login', undefined, { phone: '9000000007', pin });
  const results = await Promise.all(Array.from({ length: 12 }, () => guess('111222')));
  assert.equal(results.filter((r) => r.status === 401).length, 5);
  assert.equal((await guess('482913')).status, 429);
  const { pin } = await ok('POST', `/members/${m.me.id}/reset-pin`, main.token);
  assert.equal((await call('GET', '/me', m.token)).status, 401);
  const back = (await guess(pin)).data;
  assert.equal(back.me.must_change_pin, true);
  assert.equal((await call('POST', '/me/pin', back.token, { oldPin: pin, newPin: '123456' })).status, 400);
  assert.equal((await call('POST', '/me/pin', back.token, { oldPin: '000001', newPin: '594827' })).status, 400);
  await ok('POST', '/me/pin', back.token, { oldPin: pin, newPin: '594827' });
  assert.equal((await guess('594827')).data.me.must_change_pin, false);
});

test('members who moved out lose access but stay in reports', async () => {
  const m = await join('Member', '9000000008');
  const e = await event();
  await ok('POST', `/events/${e.id}/checkin`, m.token, here(e));
  await ok('PATCH', `/members/${m.me.id}`, main.token, { status: 'left' });
  assert.equal((await call('GET', '/me', m.token)).status, 401);
  assert.equal((await call('POST', '/login', undefined, { phone: '9000000008', pin: '482913' })).status, 401);
  const month = e.starts_at.slice(0, 7);
  const report = await ok('GET', `/report?from=2020-01&to=${Number(month.slice(0, 4)) + 1}-12`, main.token);
  assert.equal(report.members.find((x: any) => x.id === m.me.id).count, 1);
  const again = await join('Member', '9000000008');
  assert.equal(again.me.id, m.me.id);
});

test('QR check-in needs the right code, place and time', async () => {
  const m = await join('Member', '9000000009');
  const e = await event();
  const tryIt = (ev: any, over = {}) => call('POST', `/events/${ev.id}/checkin`, m.token, here(ev, over));
  assert.equal((await tryIt(e, { code: 'wrong' })).status, 400);
  assert.match((await tryIt(e, { lat: 12.9716, lng: 77.5946 })).data.error, /11\.\d km from the venue/);
  assert.equal((await tryIt(e, { lat: VENUE.lat + 0.0008 })).status, 403); // ~89 m, more than 50 + 10
  assert.equal((await tryIt(e, { lat: VENUE.lat + 0.0012, accuracy: 99 })).status, 403);
  assert.equal((await tryIt(e, { accuracy: 5000 })).status, 400);
  assert.equal((await tryIt(e, { mocked: true })).status, 403);
  const wide = await event({ radiusM: 200 });
  assert.equal((await tryIt(wide, { lat: VENUE.lat + 0.0019, accuracy: 90 })).status, 403); // ~211 m: never beyond 200
  assert.equal((await tryIt(wide, { lat: VENUE.lat + 0.0017 })).status, 200); // ~189 m
  assert.equal((await call('POST', '/events', main.token, { ...wide, startsAt: wide.starts_at, endsAt: wide.ends_at, radiusM: 201 })).status, 400);
  const done = await tryIt(e, { lat: VENUE.lat + 0.0005, guests: 2, guestNames: ['Meena'] }); // ~56 m
  assert.equal(done.status, 200);
  assert.deepEqual([done.data.my_attendance.guests, done.data.my_attendance.guest_names], [2, ['Meena']]);
  assert.equal((await tryIt(e, { guests: 1, guestNames: ['A', 'B'] })).status, 400);
  const at = (h: number) => ({ startsAt: new Date(Date.now() + h * HOUR).toISOString(), endsAt: new Date(Date.now() + (h + 1) * HOUR).toISOString() });
  assert.match((await tryIt(await event(at(3)))).data.error, /^Attendance opens on \d+ \w+, \d+:\d\d [ap]m$/);
  assert.match((await tryIt(await event(at(-3)))).data.error, /closed/);
  assert.match((await tryIt(await event({ lat: null, lng: null }))).data.error, /not set up/);
  assert.match((await tryIt(await event({ cancelled: true }))).data.error, /cancelled/);
});

test('two admins marking the same member count once', async () => {
  const a = await admin('Secretary', '9000000010');
  const p = await ok('POST', '/members', main.token, { name: 'Lakshmi' });
  const e = await event();
  await Promise.all([main, a, main, a].map((x, i) => ok('PUT', `/events/${e.id}/attendance/${p.id}`, x.token, { guests: i })));
  assert.equal((await ok('GET', `/events/${e.id}/attendance`, main.token)).attendance.length, 1);
  await ok('DELETE', `/events/${e.id}/attendance/${p.id}`, a.token);
  await ok('DELETE', `/events/${e.id}/attendance/${p.id}`, a.token);
  assert.equal((await ok('GET', `/events/${e.id}`, main.token)).present_members, 0);
});

test('RSVP totals, feedback author and event deletion', async () => {
  const m = await join('Kiran', '9000000011');
  const e = await event();
  await ok('PUT', `/events/${e.id}/rsvp`, m.token, { coming: true, guests: 3, guestNames: ['Asha', ' '] });
  const seen = await ok('GET', `/events/${e.id}`, main.token);
  assert.deepEqual([seen.coming_members, seen.coming_guests], [1, 3]);
  await ok('PUT', `/events/${e.id}/rsvp`, m.token, { coming: false, guests: 3 });
  assert.equal((await ok('GET', `/events/${e.id}`, main.token)).coming_guests, 0);
  await ok('POST', `/events/${e.id}/feedback`, m.token, { kind: 'complaint', message: 'Food ran out' });
  const [f] = await ok('GET', `/events/${e.id}/feedback`, main.token);
  assert.deepEqual([f.name, f.phone, f.kind, f.message], ['Kiran', '9000000011', 'complaint', 'Food ran out']);
  const a = await admin('Secretary', '9000000012');
  assert.equal((await call('DELETE', `/events/${e.id}`, a.token)).status, 409);
  await ok('DELETE', `/events/${(await event()).id}`, a.token);
});

test('import skips bad and repeated rows and keeps the rest', async () => {
  const r = await ok('POST', '/members/import', main.token, { rows: [
    { name: 'One', phone: '98765 11111' }, { name: 'Two', phone: '+919876511111' }, { name: 'Three', phone: '12345' },
    { name: '', phone: '9876522222' }, { name: 'No phone', phone: '' },
  ] });
  assert.equal(r.added, 2);
  assert.deepEqual(r.skipped.map((s: any) => s.row), [2, 3, 4]);
});

test('report covers exactly the chosen months, in Indian time', async () => {
  const p = await ok('POST', '/members', main.token, { name: 'Old member', joinedOn: '2026-01-15' });
  const on = (name: string, startsAt: string) =>
    event({ name, startsAt, endsAt: new Date(Date.parse(startsAt) + HOUR).toISOString() });
  await on('Before', '2026-02-28T23:30:00+05:30');
  const first = await on('First', '2026-03-01T00:30:00+05:30'); // still February in UTC
  await on('Last', '2026-04-30T23:30:00+05:30');
  await on('After', '2026-05-01T00:30:00+05:30');
  await ok('PUT', `/events/${first.id}/attendance/${p.id}`, main.token, { guests: 4 });
  const r = await ok('GET', '/report?from=2026-03&to=2026-04', main.token);
  assert.deepEqual(r.events.map((e: any) => e.name), ['First', 'Last']);
  const row = r.members.find((m: any) => m.id === p.id);
  assert.deepEqual([row.count, row.held, row.guests], [1, 2, 4]);
  const held = async (joinedOn: string | null) => {
    await ok('PATCH', `/members/${p.id}`, main.token, { joinedOn });
    return (await ok('GET', '/report?from=2026-03&to=2026-04', main.token)).members.find((m: any) => m.id === p.id).held;
  };
  assert.equal(await held('2026-04-10'), 2); // the one attended still counts
  assert.equal(await held('2026-05-01'), 1);
  assert.equal(await held(null), 2);
  assert.equal((await call('GET', '/report?from=2026-05&to=2026-04', main.token)).status, 400);
});

test('reminders are sent once', async () => {
  const start = Date.now() + 24 * HOUR;
  await event({ name: 'Tomorrow event', startsAt: new Date(start).toISOString(), endsAt: new Date(start + HOUR).toISOString() });
  await event({ name: 'Quiet', remind: false, startsAt: new Date(start).toISOString(), endsAt: new Date(start + HOUR).toISOString() });
  assert.equal((await call('GET', '/cron/reminders')).status, 401);
  assert.equal((await ok('GET', '/cron/reminders', 'cron')).sent, 1);
  assert.equal((await ok('GET', '/cron/reminders', 'cron')).sent, 0);
  assert.equal((await ok('GET', '/notices', main.token))[0].title, 'Tomorrow: Tomorrow event');
});

test('notices are saved even when push is not set up', async () => {
  const r = await ok('POST', '/notices', main.token, { title: 'Meeting', body: 'Sunday 10 AM' });
  assert.deepEqual([r.phones, r.pushReady], [0, false]);
  assert.equal((await ok('GET', '/notices', main.token)).length, 1);
});

test('push goes to active members only, and forgets uninstalled phones', async (t) => {
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const m = await join('Member', '9000000012');
  const gone = await join('Moved', '9000000013');
  process.env.FIREBASE_SERVICE_ACCOUNT = JSON.stringify({
    project_id: 'demo', client_email: 'x@demo', private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
  });
  t.after(() => { delete process.env.FIREBASE_SERVICE_ACCOUNT; });
  await ok('POST', '/devices', main.token, { token: 'phone-of-main' });
  await ok('POST', '/devices', m.token, { token: 'uninstalled-phone' });
  await ok('POST', '/devices', gone.token, { token: 'phone-of-moved' });
  await ok('PATCH', `/members/${gone.me.id}`, main.token, { status: 'left' });

  const sent: any[] = [];
  t.mock.method(globalThis, 'fetch', async (url: string, init: any) => {
    if (url === 'https://oauth2.googleapis.com/token') {
      const [head, claims, signature] = init.body.get('assertion').split('.');
      assert.ok(createVerify('RSA-SHA256').update(`${head}.${claims}`).verify(publicKey, signature, 'base64url'));
      return Response.json({ access_token: 'google', expires_in: 3600 });
    }
    assert.equal(url, 'https://fcm.googleapis.com/v1/projects/demo/messages:send');
    assert.equal(init.headers.authorization, 'Bearer google');
    const { message } = JSON.parse(init.body);
    sent.push(message);
    return new Response('{}', { status: message.token === 'uninstalled-phone' ? 404 : 200 });
  });
  const r = await ok('POST', '/notices', main.token, { title: 'Meeting', body: 'Sunday 10 AM' });
  assert.deepEqual([r.phones, r.pushReady], [1, true]);
  assert.deepEqual(sent.map((x) => x.token).sort(), ['phone-of-main', 'uninstalled-phone']);
  assert.deepEqual(sent[0].notification, { title: 'Meeting', body: 'Sunday 10 AM' });
  await ok('POST', '/notices', main.token, { title: 'Again', body: 'Sunday 10 AM' });
  assert.equal(sent.length, 3);
});

test('only main admins set tags, but any admin approves a request', async () => {
  const a = await admin('Admin', '9000000030');
  const m = await join('Member', '9000000031');
  await ok('PATCH', `/members/${m.me.id}`, main.token, { tag: 'Secretary' });
  assert.equal((await call('PATCH', `/members/${m.me.id}`, a.token, { tag: 'President' })).status, 403);
  assert.equal((await call('PATCH', `/members/${m.me.id}`, a.token, { tag: '' })).status, 403);
  assert.equal((await call('POST', '/members', a.token, { name: 'Typed', tag: 'President' })).status, 403);
  await ok('POST', '/members', a.token, { name: 'Typed', tag: '' });
  // Older apps send the unchanged tag with every edit.
  assert.equal((await ok('PATCH', `/members/${m.me.id}`, a.token, { name: 'Renamed', tag: 'Secretary' })).tag, 'Secretary');
  await ok('PATCH', '/me', m.token, { requestedTag: 'Treasurer' });
  assert.equal((await ok('POST', `/members/${m.me.id}/tag`, a.token, { approve: true })).tag, 'Treasurer');
  await ok('PATCH', '/me', a.token, { requestedTag: 'President' });
  assert.equal((await call('POST', `/members/${a.me.id}/tag`, a.token, { approve: true })).status, 403);
  await ok('POST', `/members/${a.me.id}/tag`, main.token, { approve: true });
});

test('feedback can be about an event or about the association', async () => {
  const m = await join('Member', '9000000032');
  const e = await event();
  await ok('POST', `/events/${e.id}/feedback`, m.token, { kind: 'feedback', message: 'Nice food' });
  await ok('POST', '/feedback', m.token, { kind: 'complaint', message: 'Street light broken' });
  assert.equal((await call('GET', '/feedback', m.token)).status, 403);
  const all = await ok('GET', '/feedback', main.token);
  assert.deepEqual(all.map((f: any) => [f.message, f.event_name, f.kind]), [['Street light broken', null, 'complaint'], ['Nice food', 'Ugadi', 'feedback']]);
  assert.deepEqual((await ok('GET', `/events/${e.id}/feedback`, main.token)).map((f: any) => f.message), ['Nice food']);
  const { token } = await ok('POST', '/register', undefined, { name: 'Waiting', phone: '9000000033', pin: '482913' });
  assert.equal((await call('POST', '/feedback', token, { kind: 'feedback', message: 'Hello' })).status, 403);
});

/** A browser that can read what is sent to it (RFC 8291). */
function browser(endpoint: string) {
  const ecdh = createECDH('prime256v1');
  const pub = ecdh.generateKeys();
  const auth = randomBytes(16);
  const hkdf = (key: Buffer, salt: Buffer, info: Buffer, n: number) => Buffer.from(hkdfSync('sha256', key, salt, info, n));
  return {
    subscription: { endpoint, p256dh: pub.toString('base64url'), auth: auth.toString('base64url') },
    read(data: Uint8Array) {
      const b = Buffer.from(data);
      const salt = b.subarray(0, 16);
      const sender = b.subarray(21, 21 + b[20]);
      const secret = hkdf(ecdh.computeSecret(sender), auth, Buffer.concat([Buffer.from('WebPush: info\0'), pub, sender]), 32);
      const body = b.subarray(21 + b[20]);
      const d = createDecipheriv('aes-128-gcm', hkdf(secret, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16),
        hkdf(secret, salt, Buffer.from('Content-Encoding: nonce\0'), 12));
      d.setAuthTag(body.subarray(-16));
      const text = Buffer.concat([d.update(body.subarray(0, -16)), d.final()]).toString();
      return JSON.parse(text.slice(0, text.lastIndexOf('\x02')));
    },
  };
}

test('browsers get notifications, encrypted and signed', async (t) => {
  const m = await join('Member', '9000000034');
  const a = await admin('Admin', '9000000035');
  const mine = browser('https://updates.push.services.mozilla.com/wpush/v2/member');
  const his = browser('https://fcm.googleapis.com/fcm/send/admin');
  const off = browser('https://web.push.apple.com/turned-off');
  for (const bad of ['http://fcm.googleapis.com/x', 'https://localhost/x', 'https://evil.com/fcm.googleapis.com', 'https://fcm.googleapis.com:8443/x', 'https://xpush.apple.com/x']) {
    assert.equal((await call('POST', '/browsers', m.token, { ...mine.subscription, endpoint: bad })).status, 400, bad);
  }
  const { key } = await ok('GET', '/browsers/key', m.token);
  assert.equal((await ok('GET', '/browsers/key', a.token)).key, key);
  await ok('POST', '/browsers', m.token, mine.subscription);
  await ok('POST', '/browsers', a.token, his.subscription);
  await ok('POST', '/browsers', a.token, off.subscription);

  const sent: { url: string; init: any }[] = [];
  t.mock.method(globalThis, 'fetch', async (url: string, init: any) => {
    sent.push({ url, init });
    return new Response(null, { status: url === off.subscription.endpoint ? 410 : 201 });
  });
  const e = await event();
  const r = await ok('POST', '/notices', main.token, { title: 'Meeting', body: 'ಸಭೆ at 10', eventId: e.id });
  assert.deepEqual([r.phones, r.browsers], [0, 2]);
  const got = sent.find((x) => x.url === mine.subscription.endpoint)!;
  assert.deepEqual(mine.read(got.init.body), { title: 'Meeting', text: 'ಸಭೆ at 10', eventId: e.id });
  const [, jwt, k] = got.init.headers.Authorization.match(/^vapid t=([^,]+), k=(.+)$/);
  assert.equal(k, key);
  const [head, claims, signature] = jwt.split('.');
  const point = Buffer.from(key, 'base64url');
  const jwk = { kty: 'EC', crv: 'P-256', x: point.subarray(1, 33).toString('base64url'), y: point.subarray(33).toString('base64url') };
  assert.ok(createVerify('SHA256').update(`${head}.${claims}`)
    .verify({ key: jwk, format: 'jwk', dsaEncoding: 'ieee-p1363' } as any, signature, 'base64url'));
  assert.equal(JSON.parse(Buffer.from(claims, 'base64url').toString()).aud, 'https://updates.push.services.mozilla.com');

  // A new registration is told to admins only, and the browser that was turned off is forgotten.
  sent.length = 0;
  await ok('POST', '/register', undefined, { name: 'Suresh', phone: '9000000036', pin: '482913' });
  assert.deepEqual(sent.map((x) => x.url), [his.subscription.endpoint]);
  assert.equal(his.read(sent[0].init.body).text, 'Suresh is waiting for approval');

  sent.length = 0;
  await ok('POST', '/browsers/remove', a.token, { endpoint: mine.subscription.endpoint }); // someone else's: ignored
  await ok('POST', '/logout', a.token, { device: his.subscription.endpoint });
  await ok('POST', '/notices', main.token, { title: 'Again', body: 'Hello' });
  assert.deepEqual(sent.map((x) => x.url), [mine.subscription.endpoint]);
});

test('a new main admin needs the approval of another main admin', async () => {
  const [b, c, d] = [await admin('Bala', '9000000040'), await admin('Chitra', '9000000041'), await join('Divya', '9000000042')];
  const role = (id: string, by: { token: string }, to: string) => call('PUT', `/members/${id}/role`, by.token, { role: to });
  assert.equal((await role(b.me.id, main, 'main_admin')).data.role, 'main_admin'); // the only one has nobody to ask

  const asked = (await role(c.me.id, main, 'main_admin')).data;
  assert.deepEqual([asked.role, asked.main_admin_requested_by], ['admin', main.me.id]);
  assert.equal((await role(c.me.id, main, 'main_admin')).data.role, 'admin'); // asking twice is not approving
  assert.equal((await role(c.me.id, c, 'main_admin')).status, 403);
  const done = (await role(c.me.id, b, 'main_admin')).data;
  assert.deepEqual([done.role, done.main_admin_requested_by], ['main_admin', null]);

  // Rejected, and then a fresh proposal is needed.
  await role(d.me.id, main, 'main_admin');
  assert.deepEqual([(await role(d.me.id, b, 'member')).data].map((m) => [m.role, m.main_admin_requested_by]), [['member', null]]);
  assert.equal((await role(d.me.id, b, 'main_admin')).data.role, 'member');
  // A proposal ends when the one who made it is no longer a main admin.
  await role(b.me.id, main, 'member');
  assert.equal((await role(d.me.id, c, 'main_admin')).data.role, 'member');
  assert.equal((await role(d.me.id, main, 'main_admin')).data.role, 'main_admin');
});

test('two main admins proposing at the same moment make exactly one decision', async () => {
  const [b, d] = [await admin('Bala', '9000000043'), await join('Divya', '9000000044')];
  await ok('PUT', `/members/${b.me.id}/role`, main.token, { role: 'main_admin' });
  await Promise.all([main, b].map((x) => ok('PUT', `/members/${d.me.id}/role`, x.token, { role: 'main_admin' })));
  const m = (await ok('GET', '/members', main.token)).find((x: any) => x.id === d.me.id);
  assert.deepEqual([m.role, m.main_admin_requested_by], ['main_admin', null]);
});

test('notifications allowed while registering start once approved', async (t) => {
  const { token, me } = await ok('POST', '/register', undefined, { name: 'Asha', phone: '9000000050', pin: '482913' });
  const other = await ok('POST', '/register', undefined, { name: 'Stranger', phone: '9000000051', pin: '482913' });
  const mine = browser('https://fcm.googleapis.com/fcm/send/waiting');
  const his = browser('https://fcm.googleapis.com/fcm/send/rejected');
  await ok('POST', '/browsers', token, mine.subscription);
  await ok('POST', '/browsers', other.token, his.subscription);
  await ok('POST', '/devices', token, { token: 'phone-of-waiting' });

  const sent: string[] = [];
  t.mock.method(globalThis, 'fetch', async (url: string) => { sent.push(url); return new Response(null, { status: 201 }); });
  const notice = () => ok('POST', '/notices', main.token, { title: 'Meeting', body: 'Today' });
  await notice();
  assert.deepEqual(sent, []);

  await ok('POST', `/registrations/${me.id}/approve`, main.token, {});
  await ok('POST', `/registrations/${other.me.id}/reject`, main.token);
  await notice();
  assert.deepEqual(sent, [mine.subscription.endpoint]);
  const { rows } = await db().query('select member_id, registration_id from devices');
  assert.deepEqual(rows, [{ member_id: (await ok('GET', '/me', token)).id, registration_id: null }]);

  // Logging out while still waiting forgets the browser too.
  const third = await ok('POST', '/register', undefined, { name: 'Third', phone: '9000000052', pin: '482913' });
  await ok('POST', '/browsers', third.token, his.subscription);
  await ok('POST', '/logout', third.token, { device: his.subscription.endpoint });
  assert.equal((await db().query('select 1 from browsers')).rowCount, 1);

  // The switch in the Android app: only the phone's own person can turn it off.
  await ok('POST', '/devices/remove', main.token, { token: 'phone-of-waiting' });
  assert.equal((await db().query('select 1 from devices')).rowCount, 1);
  await ok('POST', '/devices/remove', token, { token: 'phone-of-waiting' });
  assert.equal((await db().query('select 1 from devices')).rowCount, 0);
});

test('members see how to reach each other, and nothing more', async () => {
  const a = await join('Asha', '9000000060');
  const b = await join('Bala', '9000000061');
  const gone = await join('Gone', '9000000062');
  for (const x of [b, gone]) await ok('PATCH', '/me', x.token, { photo: JPEG, requestedTag: 'Treasurer' });
  const meena = await ok('POST', '/family', b.token, { name: 'Meena', relation: 'Daughter' });
  const removed = await ok('POST', '/family', b.token, { name: 'Ravi' });
  await ok('DELETE', `/family/${removed.id}`, b.token);
  await ok('POST', '/members', main.token, { name: 'Typed in', phone: '9000000063' });
  await ok('PATCH', `/members/${gone.me.id}`, main.token, { status: 'left' });

  const seen = await ok('GET', '/members', a.token);
  assert.deepEqual(seen.map((m: any) => m.name), ['Asha', 'Bala', 'President', 'Typed in']);
  assert.deepEqual(seen[1], { id: b.me.id, name: 'Bala', phone: '9000000061', photo_version: 1, tag: null, role: 'member',
    family: [{ id: meena.id, name: 'Meena', relation: 'Daughter', removed: false }] });
  assert.equal((await call('PUT', `/family/${meena.id}`, a.token, { name: 'Changed' })).status, 404);
  assert.equal((await call('GET', `/members/${b.me.id}/photo`, a.token)).status, 200);
  assert.equal((await call('GET', `/members/${gone.me.id}/photo`, a.token)).status, 404);

  // Members are not told who the admins are, but admins are.
  assert.deepEqual([...new Set(seen.map((m: any) => m.role))], ['member']);
  const all = await ok('GET', '/members', main.token);
  assert.equal(all.length, 5);
  assert.equal(all.find((m: any) => m.name === 'President').role, 'main_admin');
  assert.equal(all.find((m: any) => m.name === 'Bala').family[0].name, 'Meena');
  assert.equal((await call('GET', '/members')).status, 401);
});

test('each event has its own attendance times, 1 hour around it unless changed', async () => {
  const m = await join('Member', '9000000070');
  const at = (from: number, to: number, over = {}) => event(
    { startsAt: new Date(Date.now() + from * HOUR).toISOString(), endsAt: new Date(Date.now() + to * HOUR).toISOString(), ...over });
  const status = async (e: any) => (await call('POST', `/events/${e.id}/checkin`, m.token, here(e))).status;

  const usual = await at(0.9, 3);
  assert.deepEqual([usual.checkin_before_min, usual.checkin_after_min], [60, 60]);
  assert.equal(await status(usual), 200);
  assert.equal(await status(await at(1.1, 3)), 400);
  assert.equal(await status(await at(-3, -0.9)), 200);
  assert.equal(await status(await at(-3, -1.1)), 400);

  const early = await at(5, 6, { checkinBeforeMin: 360, checkinAfterMin: 0 });
  assert.equal(await status(early), 200);
  assert.equal(await status(await at(-1, 3, { checkinAfterMin: -210 })), 400); // closed half an hour after the start
  assert.equal(await status(await at(-1, 3, { checkinAfterMin: -90 })), 200);
  assert.equal(await status(await at(-0.1, 3, { checkinBeforeMin: -30 })), 400); // opens half an hour after the start

  // Members are told the times too, and an old app that does not know them changes nothing.
  const seen = (await ok('GET', '/events', m.token)).find((x: any) => x.id === early.id);
  assert.deepEqual([seen.checkin_before_min, seen.checkin_after_min], [360, 0]);
  const same = { name: 'Renamed', startsAt: early.starts_at, endsAt: early.ends_at };
  assert.deepEqual(await ok('PUT', `/events/${early.id}`, main.token, same).then((e) => [e.name, e.checkin_before_min, e.checkin_after_min]), ['Renamed', 360, 0]);
  const wrong = await call('PUT', `/events/${early.id}`, main.token, { ...same, checkinBeforeMin: -30, checkinAfterMin: -45 });
  assert.equal(wrong.data.error, 'Attendance must close after it opens');
});

test('admins can correct a notice', async (t) => {
  const a = await admin('Secretary', '9000000071');
  const m = await join('Member', '9000000072');
  await ok('POST', '/browsers', m.token, browser('https://fcm.googleapis.com/fcm/send/notice').subscription);
  let sent = 0;
  t.mock.method(globalThis, 'fetch', async () => { sent++; return new Response(null, { status: 201 }); });
  const { notice } = await ok('POST', '/notices', main.token, { title: 'Meting', body: 'At 10' });
  assert.equal(sent, 1);
  const changed = await ok('PUT', `/notices/${notice.id}`, a.token, { title: ' Meeting ', body: 'At 11' });
  assert.deepEqual(changed, { ...notice, title: 'Meeting', body: 'At 11' });
  assert.deepEqual(await ok('GET', '/notices', m.token), [changed]);
  assert.equal(sent, 1); // not notified again
  assert.equal((await call('PUT', `/notices/${notice.id}`, m.token, { title: 'Hacked', body: 'Hacked' })).status, 403);
  assert.equal((await call('PUT', `/notices/${notice.id}`, a.token, { title: '', body: 'At 11' })).status, 400);
  assert.equal((await call('PUT', `/notices/${main.me.id}`, a.token, { title: 'None', body: 'None' })).status, 404);
  assert.equal((await ok('GET', '/activity', main.token))[0].action, 'Edited notification "Meeting"');
});

test('admins cannot tell who the main admins are', async () => {
  const a = await admin('Secretary', '9000000080');
  const b = await admin('Treasurer', '9000000081');
  const m = await join('Member', '9000000082', { tag: 'Block captain' });
  const boss = main.me.id;
  const roles = async (t: string) => Object.fromEntries((await ok('GET', '/members', t)).map((x: any) => [x.name, x.role]));
  assert.deepEqual(await roles(a.token), { President: 'admin', Secretary: 'admin', Treasurer: 'admin', Member: 'member' });
  assert.deepEqual(await roles(main.token), { President: 'main_admin', Secretary: 'admin', Treasurer: 'admin', Member: 'member' });

  // The main admin does everything only they can.
  await ok('PUT', `/members/${b.me.id}/role`, main.token, { role: 'main_admin' });
  await ok('PUT', `/members/${m.me.id}/role`, main.token, { role: 'main_admin' }); // now needs the other one
  await ok('PATCH', `/members/${a.me.id}`, main.token, { name: 'Secretary Two' });
  await ok('PATCH', `/members/${m.me.id}`, main.token, { tag: 'Guest' });
  await ok('POST', `/members/${a.me.id}/reset-pin`, main.token);
  await ok('POST', '/members', main.token, { name: 'Tagged', tag: 'Guest' });
  const again = await call('POST', '/login', undefined, { phone: '9000000080', pin: '482913' });
  assert.equal(again.status, 401);
  const c = await admin('Joint Secretary', '9000000083');

  const list = await ok('GET', '/members', c.token);
  assert.ok(!JSON.stringify(list).includes('"main_admin"'), 'no trace in the list');
  assert.deepEqual(list.filter((x: any) => x.main_admin_requested_by), []);
  const changed = await ok('PATCH', `/members/${m.me.id}`, c.token, { name: 'Member Two' });
  assert.equal(changed.main_admin_requested_by, null);
  const seen = (await ok('GET', '/activity', c.token)).map((x: any) => x.action);
  assert.ok(seen.includes('Edited member Member Two') && seen.includes('Approved registration of Member'));
  assert.deepEqual(seen.filter((x: string) => /Changed|Proposed|main admin|Secretary Two|Reset PIN|Tagged|Edited member Member$/.test(x)), []);
  const all = (await ok('GET', '/activity', main.token)).map((x: any) => x.action);
  for (const x of ['Changed Treasurer to main admin', 'Proposed Member as main admin', 'Edited member Secretary Two', 'Reset PIN of Secretary Two', 'Added member Tagged']) {
    assert.ok(all.includes(x), x);
  }

  // Admins treat them all alike, and can neither take nor ask for more rights.
  const refused = await Promise.all([boss, a.me.id].map((id) => call('PATCH', `/members/${id}`, c.token, { name: 'Hacked' })));
  assert.deepEqual(refused[0], refused[1]);
  assert.equal(refused[0].status, 403);
  for (const id of [c.me.id, m.me.id]) assert.equal((await call('PUT', `/members/${id}/role`, c.token, { role: 'main_admin' })).status, 403);
  assert.equal((await call('GET', '/activity?kind=rights', m.token)).status, 403);
  assert.deepEqual(await ok('GET', '/activity?kind=rights', c.token), []);
});

test('a main admin can delete anything, an admin only notices and unused events', async () => {
  const a = await admin('Secretary', '9000000084');
  const m = await join('Member', '9000000085');
  const [used, other] = [await event({ name: 'Used' }), await event({ name: 'Other' })];
  for (const e of [used, other]) {
    await ok('POST', `/events/${e.id}/checkin`, m.token, here(e));
    await ok('POST', `/events/${e.id}/feedback`, m.token, { kind: 'complaint', message: `About ${e.name}` });
  }
  await ok('POST', '/feedback', m.token, { kind: 'feedback', message: 'In general' });
  await ok('POST', '/notices', a.token, { title: 'About used', body: 'Come', eventId: used.id });
  const { notice } = await ok('POST', '/notices', main.token, { title: 'Wrong', body: 'Oops' });

  assert.equal((await call('DELETE', `/events/${used.id}`, a.token)).status, 409);
  assert.equal((await call('DELETE', `/events/${used.id}`, m.token)).status, 403);
  assert.equal((await ok('GET', `/events/${used.id}/feedback`, main.token)).length, 1);
  await ok('DELETE', `/events/${used.id}`, main.token);
  assert.equal((await call('DELETE', `/events/${used.id}`, main.token)).status, 404);
  const month = new Date(Date.now() + 5.5 * HOUR).toISOString().slice(0, 7);
  const before = new Date(Date.now() - HOUR + 5.5 * HOUR).toISOString().slice(0, 7);
  assert.deepEqual((await ok('GET', `/report?from=${before}&to=${month}`, main.token)).events.map((e: any) => [e.name, e.members]), [['Other', 1]]);
  assert.deepEqual((await ok('GET', '/notices', m.token)).map((n: any) => n.title), ['Wrong']);

  assert.equal((await call('DELETE', `/notices/${notice.id}`, m.token)).status, 403);
  await ok('DELETE', `/notices/${notice.id}`, a.token);
  assert.equal((await call('DELETE', `/notices/${notice.id}`, a.token)).status, 404);
  assert.deepEqual(await ok('GET', '/notices', m.token), []);

  const left = await ok('GET', '/feedback', main.token);
  assert.deepEqual(left.map((f: any) => f.message), ['In general', 'About Other']);
  for (const t of [a, m]) assert.equal((await call('DELETE', `/feedback/${left[1].id}`, t.token)).status, 403);
  await ok('DELETE', `/feedback/${left[1].id}`, main.token);
  assert.deepEqual((await ok('GET', '/feedback', a.token)).map((f: any) => f.message), ['In general']);

  const seen = async (t: string) => (await ok('GET', '/activity', t)).map((x: any) => x.action).filter((x: string) => x.startsWith('Deleted'));
  assert.deepEqual(await seen(a.token), ['Deleted notification "Wrong"']);
  assert.deepEqual(await seen(main.token), ['Deleted complaint from Member', 'Deleted notification "Wrong"', 'Deleted event Used with its attendance and feedback']);
  const unused = await event({ name: 'Unused' });
  await ok('DELETE', `/events/${unused.id}`, a.token);
  assert.equal((await seen(a.token))[0], 'Deleted event Unused');
});

test('activity can be searched and filtered', async () => {
  const a = await admin('Asha Rao', '9000000086');
  await ok('POST', '/notices', a.token, { title: 'Water 50% off_today', body: 'Text' });
  await ok('POST', '/members', a.token, { name: 'Edited event Kumar' });
  const e = await event({ name: 'Ugadi' });
  await ok('DELETE', `/events/${e.id}`, main.token);
  const find = async (query: string, t = main.token) => (await ok('GET', `/activity?${query}`, t)).map((x: any) => x.action);

  assert.deepEqual(await find('q=WATER%20asha'), ['Sent notification "Water 50% off_today"']);
  assert.deepEqual(await find('q=%25'), ['Sent notification "Water 50% off_today"']); // % is a plain character
  assert.deepEqual(await find('q=nothing'), []);
  assert.deepEqual(await find('kind=events'), ['Deleted event Ugadi', 'Created event Ugadi']);
  assert.deepEqual(await find('kind=members'), ['Added member Edited event Kumar']);
  assert.deepEqual(await find('kind=requests'), ['Approved registration of Asha Rao']);
  assert.deepEqual(await find('kind=rights'), ['Changed Asha Rao to admin']);
  assert.deepEqual(await find(`actor=${a.me.id}&kind=notices`), ['Sent notification "Water 50% off_today"']);
  assert.equal((await find(`actor=${a.me.id}`)).length, 2);

  await db().query(`update activity_log set created_at = '2026-03-31T18:30:00Z' where action = 'Created event Ugadi'`); // 1 April in India
  assert.deepEqual(await find('from=2026-04-01&to=2026-04-01'), ['Created event Ugadi']);
  assert.deepEqual(await find('to=2026-03-31'), []);
  assert.equal((await find('from=2026-04-02')).length, 5);
  for (const bad of ['kind=nope', 'actor=1', 'from=2026-13-45', 'to=yesterday']) assert.equal((await call('GET', `/activity?${bad}`, main.token)).status, 400, bad);
});

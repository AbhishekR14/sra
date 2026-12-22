import assert from 'node:assert/strict';
import { createVerify, generateKeyPairSync } from 'node:crypto';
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
  await c.end();
  await migrate(url);
  await migrate(url); // running it again must be harmless
});
beforeEach(async () => {
  await db().query('truncate members, registrations, events, activity_log, rate_limits cascade');
  main = await ok('POST', '/register', undefined, { name: 'President', phone: '9000000001', pin: '739154', setupCode: 'let-me-in' });
});
after(() => db().end());

test('setup code works once only', async () => {
  assert.equal(main.me.role, 'main_admin');
  assert.equal((await ok('GET', '/config')).needsSetup, false);
  const again = { name: 'Intruder', phone: '9000000002', pin: '739154' };
  assert.equal((await call('POST', '/register', undefined, { ...again, setupCode: 'let-me-in' })).status, 409);
  assert.equal((await call('POST', '/register', undefined, { ...again, setupCode: 'nope' })).status, 403);
});

test('nobody gets in before an admin approves', async () => {
  const input = { name: 'Asha Rao', phone: '+91 98765 43210', pin: '482913', photo: JPEG, tag: 'Treasurer' };
  assert.deepEqual(await ok('POST', '/register', undefined, input), { pending: true });
  assert.equal((await call('POST', '/register', undefined, input)).status, 409);
  assert.deepEqual(await ok('POST', '/login', undefined, { phone: '09876543210', pin: '482913' }), { pending: true });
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

test('registering takes over the entry an admin typed in', async () => {
  const entry = await ok('POST', '/members', main.token, { name: 'Ravi', phone: '9876500000' });
  const e = await event();
  await ok('PUT', `/events/${e.id}/attendance/${entry.id}`, main.token, { guests: 2 });
  const ravi = await join('Ravi Kumar', '9876500000');
  assert.equal(ravi.me.id, entry.id);
  assert.equal((await ok('GET', '/events', ravi.token))[0].my_attendance.guests, 2);
});

test('members cannot use admin features or see other people', async () => {
  const m = await join('Member', '9000000003');
  const e = await event();
  const calls: [string, string, unknown?][] = [
    ['GET', '/members'], ['POST', '/members', { name: 'Xx' }], ['POST', '/members/import', { rows: [{ name: 'Xx' }] }],
    ['PATCH', `/members/${m.me.id}`, { tag: 'President' }], ['PUT', `/members/${m.me.id}/role`, { role: 'admin' }],
    ['POST', `/members/${main.me.id}/reset-pin`], ['GET', `/members/${main.me.id}/photo`],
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
  await ok('PATCH', `/members/${m.me.id}`, a.token, { tag: 'Block captain' });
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
  assert.equal((await tryIt(e, { lat: VENUE.lat + 0.0025 })).status, 403); // ~278 m
  assert.equal((await tryIt(e, { lat: VENUE.lat + 0.0025, accuracy: 199 })).status, 403);
  assert.equal((await tryIt(e, { accuracy: 5000 })).status, 400);
  assert.equal((await tryIt(e, { mocked: true })).status, 403);
  const done = await tryIt(e, { lat: VENUE.lat + 0.0012, guests: 2, guestNames: ['Meena'] }); // ~133 m
  assert.equal(done.status, 200);
  assert.deepEqual([done.data.my_attendance.guests, done.data.my_attendance.guest_names], [2, ['Meena']]);
  assert.equal((await tryIt(e, { guests: 1, guestNames: ['A', 'B'] })).status, 400);
  const at = (h: number) => ({ startsAt: new Date(Date.now() + h * HOUR).toISOString(), endsAt: new Date(Date.now() + (h + 1) * HOUR).toISOString() });
  assert.match((await tryIt(await event(at(3)))).data.error, /opens 2 hours before/);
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
  assert.equal((await call('DELETE', `/events/${e.id}`, main.token)).status, 409);
  await ok('DELETE', `/events/${(await event()).id}`, main.token);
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
  process.env.FIREBASE_SERVICE_ACCOUNT = JSON.stringify({
    project_id: 'demo', client_email: 'x@demo', private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
  });
  t.after(() => { delete process.env.FIREBASE_SERVICE_ACCOUNT; });
  const m = await join('Member', '9000000012');
  const gone = await join('Moved', '9000000013');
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

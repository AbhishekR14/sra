import { createSign } from 'node:crypto';
import webpush from 'web-push';
import { db, one, rows } from './db.js';
import { env } from './env.js';

export interface Message { title: string; text: string; eventId?: string | null }
export type Audience = 'everyone' | 'admins' | 'main admins';

const ROLES: Record<Audience, string> = {
  everyone: '', admins: ` and m.role in ('admin', 'main_admin')`, 'main admins': ` and m.role = 'main_admin'`,
};

const recipients = (to: Audience) => `m.status = 'active'${ROLES[to]}`;

/** Runs `work` on every item, 25 at a time. */
async function each<T>(items: T[], work: (item: T) => Promise<void>) {
  const queue = [...items];
  await Promise.all(Array.from({ length: 25 }, async () => {
    for (let item = queue.pop(); item !== undefined; item = queue.pop()) await work(item);
  }));
}

/**
 * Sends to phones and browsers, and returns how many of each accepted it. Never throws:
 * a failure must not undo the notice, which members can still read in the app.
 */
export async function push(to: Audience, message: Message): Promise<{ phones: number; browsers: number }> {
  const safely = (what: string, send: Promise<number>) => send.catch((e) => {
    console.error(`${what} notifications failed`, e);
    return 0;
  });
  const [phones, browsers] = await Promise.all([
    safely('Phone', toPhones(to, message)), safely('Browser', toBrowsers(to, message)),
  ]);
  return { phones, browsers };
}

// ---- Android app, through Firebase ----

interface ServiceAccount { project_id: string; client_email: string; private_key: string }

let cached: { token: string; expires: number } | undefined;

async function accessToken(sa: ServiceAccount): Promise<string> {
  if (cached && cached.expires > Date.now() + 60_000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const part = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const unsigned = `${part({ alg: 'RS256', typ: 'JWT' })}.${part({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  })}`;
  const signature = createSign('RSA-SHA256').update(unsigned).sign(sa.private_key, 'base64url');
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: `${unsigned}.${signature}`,
    }),
  });
  if (!res.ok) throw new Error(`Firebase login failed: ${res.status} ${await res.text()}`);
  const json = (await res.json()) as { access_token: string; expires_in: number };
  cached = { token: json.access_token, expires: Date.now() + json.expires_in * 1000 };
  return cached.token;
}

async function toPhones(to: Audience, { title, text, eventId }: Message): Promise<number> {
  if (!env.firebaseServiceAccount) return 0;
  const sa = JSON.parse(env.firebaseServiceAccount) as ServiceAccount;
  const token = await accessToken(sa);
  const devices = await rows<{ token: string }>(
    `select d.token from devices d join members m on m.id = d.member_id where ${recipients(to)}`);
  let sent = 0;
  const stale: string[] = [];
  await each(devices, async (device) => {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: device.token,
          notification: { title, body: text },
          data: eventId ? { eventId } : {},
          android: { priority: 'high' },
        },
      }),
      signal: AbortSignal.timeout(10_000),
    }).catch(() => undefined);
    if (res?.ok) sent++;
    else if (res?.status === 404) stale.push(device.token); // app was uninstalled
    else console.error('Push failed', res?.status, await res?.text());
  });
  if (stale.length) await db().query('delete from devices where token = any($1)', [stale]);
  return sent;
}

// ---- Website, through the browser's own push service ----

/** Browsers hand us an address to send to, so only the real push services are accepted. */
export function isPushService(endpoint: string): boolean {
  if (!URL.canParse(endpoint)) return false;
  const { protocol, hostname, port } = new URL(endpoint);
  return protocol === 'https:' && !port && (
    ['fcm.googleapis.com', 'updates.push.services.mozilla.com', 'web.push.apple.com'].includes(hostname) ||
    hostname.endsWith('.push.apple.com') || hostname.endsWith('.notify.windows.com'));
}

/** The key pair that proves notifications come from this website. Made on first use, so there is nothing to set up. */
async function keys() {
  const load = () => one<{ value: webpush.VapidKeys }>(`select value from settings where key = 'web-push'`);
  const saved = await load();
  if (saved) return saved.value;
  await db().query(`insert into settings (key, value) values ('web-push', $1) on conflict do nothing`,
    [JSON.stringify(webpush.generateVAPIDKeys())]);
  return (await load())!.value;
}

export const browserKey = async () => (await keys()).publicKey;

async function toBrowsers(to: Audience, message: Message): Promise<number> {
  const browsers = await rows<{ endpoint: string; p256dh: string; auth: string }>(
    `select b.endpoint, b.p256dh, b.auth from browsers b join members m on m.id = b.member_id where ${recipients(to)}`);
  if (!browsers.length) return 0;
  const { publicKey, privateKey } = await keys();
  let sent = 0;
  const stale: string[] = [];
  await each(browsers, async ({ endpoint, p256dh, auth }) => {
    try {
      const r = webpush.generateRequestDetails({ endpoint, keys: { p256dh, auth } }, JSON.stringify(message), {
        vapidDetails: { subject: `https://github.com/${env.githubRepo}`, publicKey, privateKey },
        TTL: 24 * 3600,
        urgency: 'high',
      });
      const res = await fetch(r.endpoint, {
        method: 'POST', headers: r.headers as Record<string, string>, body: new Uint8Array(r.body!), signal: AbortSignal.timeout(10_000),
      });
      if (res.ok) sent++;
      else if (res.status === 404 || res.status === 410) stale.push(endpoint); // turned off in the browser
      else console.error('Browser push failed', res.status, await res.text());
    } catch (e) {
      console.error('Browser push failed', e);
    }
  });
  if (stale.length) await db().query('delete from browsers where endpoint = any($1)', [stale]);
  return sent;
}

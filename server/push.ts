import { createSign } from 'node:crypto';
import { db, rows } from './db.js';
import { env } from './env.js';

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

/** Sends to the phones of all active members. Returns how many phones accepted it. */
export async function pushToMembers(title: string, text: string, eventId: string | null): Promise<number> {
  if (!env.firebaseServiceAccount) return 0;
  // A push failure must not undo the notice, which members can still read in the app.
  try {
    const sa = JSON.parse(env.firebaseServiceAccount) as ServiceAccount;
    const token = await accessToken(sa);
    const devices = await rows<{ token: string }>(
      `select d.token from devices d join members m on m.id = d.member_id where m.status = 'active'`,
    );
    let sent = 0;
    const stale: string[] = [];
    const queue = devices.map((d) => d.token);
    const worker = async () => {
      for (let device = queue.pop(); device; device = queue.pop()) {
        const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
          method: 'POST',
          headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
          body: JSON.stringify({
            message: {
              token: device,
              notification: { title, body: text },
              data: eventId ? { eventId } : {},
              android: { priority: 'high' },
            },
          }),
        }).catch(() => undefined);
        if (res?.ok) sent++;
        else if (res?.status === 404) stale.push(device); // app was uninstalled
        else console.error('Push failed', res?.status, await res?.text());
      }
    };
    await Promise.all(Array.from({ length: 25 }, worker));
    if (stale.length) await db().query('delete from devices where token = any($1)', [stale]);
    return sent;
  } catch (e) {
    console.error('Push failed', e);
    return 0;
  }
}

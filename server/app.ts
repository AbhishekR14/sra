import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { HTTPException } from 'hono/http-exception';
import { account } from './routes/account.js';
import { events } from './routes/events.js';
import { family } from './routes/family.js';
import { members } from './routes/members.js';
import { office } from './routes/office.js';

export const app = new Hono().basePath('/api');

app.use(bodyLimit({ maxSize: 1024 * 1024, onError: (c) => c.json({ error: 'That is too large to upload' }, 413) }));
app.use(async (c, next) => {
  await next();
  if (!c.res.headers.has('cache-control')) c.res.headers.set('cache-control', 'no-store');
});
// Before the member routes: they are admin-only, but members may load their own photo.
app.route('/', account);
app.route('/', family);
app.route('/', members);
app.route('/', events);
app.route('/', office);

app.notFound((c) => c.json({ error: 'Not found' }, 404));
app.onError((e, c) => {
  if (e instanceof HTTPException) return c.json({ error: e.message }, e.status);
  console.error(e);
  return c.json({ error: 'Something went wrong. Please try again.' }, 500);
});

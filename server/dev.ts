import { serve } from '@hono/node-server';
import { serveStatic } from '@hono/node-server/serve-static';
import { Hono } from 'hono';
import { app } from './app.js';

// Local stand-in for the hosting: the API plus the built website on one address.
const site = new Hono();
site.route('/', app as unknown as Hono);
site.use('/*', serveStatic({ root: './app/build/web' }));
const port = Number(process.env.PORT ?? 3000);
serve({ fetch: (r) => (new URL(r.url).pathname.startsWith('/api') ? app.fetch(r) : site.fetch(r)), port });
console.log(`http://localhost:${port}`);

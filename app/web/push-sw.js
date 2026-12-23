// Shows notifications from the association, even while the website is closed.
self.addEventListener('install', () => self.skipWaiting());

const windows = () => self.clients.matchAll({ type: 'window', includeUncontrolled: true });

self.addEventListener('push', (event) => {
  const { title, text, eventId } = event.data ? event.data.json() : {};
  event.waitUntil(Promise.all([
    self.registration.showNotification(title || 'Singapura Layout RWA', {
      body: text, icon: '/icons/Icon-192.png', badge: '/icons/badge-96.png', data: { eventId },
    }),
    windows().then((open) => open.forEach((w) => w.postMessage({ type: 'received' }))),
  ]));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const { eventId } = event.notification.data || {};
  event.waitUntil(windows().then((open) => {
    if (!open.length) return self.clients.openWindow(eventId ? `/#/event/${eventId}` : '/');
    open[0].postMessage({ type: 'open', eventId });
    return open[0].focus();
  }));
});

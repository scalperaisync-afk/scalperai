const CACHE_NAME = 'scalpin-admin-shell-v1';
const SHELL_URL = new URL('/', self.location.origin).href;
const PRECACHE_URLS = [
  SHELL_URL,
  new URL('/manifest.webmanifest', self.location.origin).href,
  new URL('/pwa.js', self.location.origin).href,
  new URL('/assets/icon-only.png', self.location.origin).href,
  new URL('/assets/pwa-icon-180.png', self.location.origin).href,
  new URL('/assets/pwa-icon-192.png', self.location.origin).href,
  new URL('/assets/pwa-icon-512.png', self.location.origin).href,
];

self.addEventListener('install', event => {
  event.waitUntil(
    caches
      .open(CACHE_NAME)
      .then(cache => cache.addAll(PRECACHE_URLS))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches
      .keys()
      .then(keys =>
        Promise.all(
          keys
            .filter(key => key.startsWith('scalpin-admin-shell-') && key !== CACHE_NAME)
            .map(key => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  const url = new URL(request.url);

  if (request.method !== 'GET' || url.origin !== self.location.origin) {
    return;
  }

  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request).catch(async () => {
        const cachedShell = await caches.match(SHELL_URL);
        return (
          cachedShell ||
          new Response('SCALPIN ADMIN is unavailable offline.', {
            status: 503,
            headers: { 'Content-Type': 'text/plain; charset=utf-8' },
          })
        );
      }),
    );
    return;
  }

  if (PRECACHE_URLS.includes(url.href)) {
    event.respondWith(
      caches.match(request).then(cached => cached || fetch(request)),
    );
  }
});

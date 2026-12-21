'use strict';

const CACHE_NAME = 'scalpin-client-shell-v2';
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
    caches.open(CACHE_NAME)
      .then(cache => cache.addAll(PRECACHE_URLS))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(key => key.startsWith('scalpin-client-shell-') && key !== CACHE_NAME)
        .map(key => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== self.location.origin) {
    return;
  }

  if (PRECACHE_URLS.includes(url.href) && request.mode !== 'navigate') {
    event.respondWith(caches.match(url.href).then(cached => cached || fetch(request)));
    return;
  }

  if (request.mode !== 'navigate') return;

  event.respondWith(
    fetch(request).then(response => {
      if (response.ok) {
        const copy = response.clone();
        event.waitUntil(caches.open(CACHE_NAME).then(cache => cache.put(SHELL_URL, copy)));
      }
      return response;
    }).catch(async () => {
      const cached = await caches.match(SHELL_URL);
      if (cached) return cached;
      return new Response('You are offline. Reconnect and try again.', {
        status: 503,
        headers: { 'Content-Type': 'text/plain; charset=utf-8' },
      });
    }),
  );
});

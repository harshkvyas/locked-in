const CACHE = 'locked-in-shell-v10';
const SHELL = ['./', './index.html', './guide.html', './styles.css', './workspace.css', './web-data.js', './backup-crypto.js', './workspace.js', './app.js', './manifest.json', './icon.svg']
  .map((path) => new URL(path, self.registration.scope).href);
self.addEventListener('install', (event) => event.waitUntil(caches.open(CACHE).then(async (cache) => {
  await cache.addAll(SHELL);
  await self.skipWaiting();
})));
self.addEventListener('activate', (event) => event.waitUntil(caches.keys().then((keys) =>
  Promise.all(keys.filter((key) => key.startsWith('locked-in-shell-') && key !== CACHE).map((key) => caches.delete(key))))
  .then(() => self.clients.claim())));
self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET' || !SHELL.includes(event.request.url)) return;
  event.respondWith(caches.open(CACHE).then(async (cache) =>
    (await cache.match(event.request)) || fetch(event.request)));
});

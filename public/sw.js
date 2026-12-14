const CACHE='nomi-v2';
self.oninstall=e=>e.waitUntil(caches.open(CACHE).then(c=>c.addAll(['pos.php','assets/style.css','assets/app.js','assets/pos.js','assets/logo.png'])).then(()=>self.skipWaiting()));
self.onactivate=e=>e.waitUntil(clients.claim());
self.onfetch=e=>{
  if(e.request.method!=='GET'||new URL(e.request.url).pathname.includes('/api/')) return;
  e.respondWith(fetch(e.request).then(r=>{
    if(r.ok&&!r.redirected){const copy=r.clone();caches.open(CACHE).then(c=>c.put(e.request,copy))}
    return r;
  }).catch(()=>caches.match(e.request)));
};
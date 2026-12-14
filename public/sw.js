const CACHE='nomi-v3';
self.oninstall=e=>e.waitUntil(caches.open(CACHE).then(c=>c.addAll(['pos.php','assets/style.css','assets/app.js','assets/pos.js','assets/logo.png'])).then(()=>self.skipWaiting()));
self.onactivate=e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(n=>n!==CACHE).map(n=>caches.delete(n)))).then(()=>clients.claim()));
self.onfetch=e=>{
  if(e.request.method!=='GET'||new URL(e.request.url).pathname.includes('/api/')) return;
  e.respondWith(fetch(e.request,{cache:'no-cache'}).then(r=>{
    if(r.ok&&!r.redirected){const copy=r.clone();caches.open(CACHE).then(c=>c.put(e.request,copy))}
    return r;
  }).catch(()=>caches.open(CACHE).then(c=>c.match(e.request))));
};
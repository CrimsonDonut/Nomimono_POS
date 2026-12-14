let csrf='', user=null;
const $=s=>document.querySelector(s), peso=n=>'₱'+Number(n).toLocaleString('en-PH',{minimumFractionDigits:2,maximumFractionDigits:2});
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>`&#${c.charCodeAt(0)};`);
async function session(){const j=await (await fetch('api/auth.php')).json();({csrf,user}=j.data)}
async function api(file,body,params){
  if(body&&!csrf) await session();
  const r=await fetch(`api/${file}.php`+(params?'?'+new URLSearchParams(params):''),
    body?{method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':csrf},body:JSON.stringify(body)}:{});
  const j=await r.json();
  if(!j.ok) throw Object.assign(new Error(j.error),{status:r.status});
  if(j.data?.csrf) csrf=j.data.csrf;
  return j.data;
}
const uuid=()=>'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,c=>(c^crypto.getRandomValues(new Uint8Array(1))[0]&15>>c/4).toString(16));
const store={get:(k,d)=>JSON.parse(localStorage.getItem(k))??d,set:(k,v)=>localStorage.setItem(k,JSON.stringify(v))};
const queueOrder=o=>store.set('queue',[...store.get('queue',[]),o]);
let syncing=false;
async function sync(){
  const q=store.get('queue',[]); if(!q.length||syncing) return; syncing=true;
  try{await session();const res=await api('pos',{action:'sync',orders:q});
    const done=new Set(res.filter(r=>r.ok).map(r=>r.client_uuid));
    store.set('queue',store.get('queue',[]).filter(o=>!done.has(o.client_uuid)));
    const bad=res.find(r=>!r.ok); if(bad) notify('An offline order did not sync: '+bad.error);
  }catch(e){}finally{syncing=false;document.dispatchEvent(new Event('synced'))}
}
addEventListener('online',sync);
const logout=async()=>{await api('auth',{action:'logout'});location='index.php'};
function notify(message){
  let d=$('#notice');
  if(!d){d=document.createElement('dialog');d.id='notice';d.innerHTML='<form method="dialog"><div></div><menu><button class="primary" autofocus>OK</button></menu></form>';document.body.append(d)}
  const box=d.querySelector('div');
  if(!d.open) box.textContent='';
  if(![...box.children].some(p=>p.textContent===message)){const p=document.createElement('p');p.textContent=message;box.append(p)}
  if(!d.open) d.showModal();
}

function toast(m,ms=3500){const t=document.createElement('div');t.className='toast';t.setAttribute('role','status');t.textContent=m;document.body.append(t);setTimeout(()=>t.remove(),ms)}
{const n=$('#net');if(n)new MutationObserver(()=>{n.dataset.s=/^(Online|Live)/.test(n.textContent)&&!/waiting/.test(n.textContent)?'ok':'warn'}).observe(n,{childList:true})}
const next={pending:['preparing','Start preparing'],preparing:['ready','Mark ready'],ready:['completed','Release & complete']};
let q=[], only='';
function ticket(o){
  const mins=Math.max(0,Math.round((Date.now()-new Date(o.created_at.replace(' ','T').replace(/([+-]\d\d)$/,'$1:00')))/60000));
  const lines=String(o.items||'').split('; ').map(t=>{const m=t.match(/^(\d+)x (.*?)(?: \+ (.*?))?(?: \((.*)\))?$/);
    return m?`<li>${m[1]} × ${esc(m[2])}<small>${esc([m[3],m[4]].filter(Boolean).join(' · '))}</small></li>`:`<li>${esc(t)}</li>`}).join('');
  return `<article class="card ticket ${o.status}${o.status!=='ready'&&mins>=15?' late':o.status!=='ready'&&mins>=10?' warn':''}"><h2>${esc(o.order_no)}<small>${o.status} · ${mins}m</small></h2><small>${o.order_type==='takeout'?'Takeaway':'Dine-in'}</small><ul>${lines}</ul>${document.body.dataset.role==='cashier'
    ?`<p class="state">${o.status==='ready'?'Ready':'Not ready'}</p>`
    :`<button data-id="${o.order_id}" data-s="${next[o.status][0]}">${next[o.status][1]}</button>`}</article>`;
}
function draw(){
  $('#tabs2').innerHTML=['','pending','preparing','ready'].map(s=>`<button data-f="${s}" aria-pressed="${s===only}">${s||'all active'} · ${q.filter(o=>!s||o.status===s).length}</button>`).join('');
  $('#orders').innerHTML=q.filter(o=>!only||o.status===only).map(ticket).join('')||'<p>No tickets here.</p>';
}
async function refresh(){try{q=await api('kitchen',null,{action:'queue'});draw();$('#net').textContent='Live'}catch(e){$('#net').textContent='Not updating: '+e.message}}
$('#tabs2').onclick=e=>{if(e.target.dataset.f!=null){only=e.target.dataset.f;draw()}};
$('#orders').onclick=async e=>{const d=e.target.dataset;if(!d.id)return;e.target.disabled=true;
  try{await api('kitchen',{action:'status',order_id:d.id,status:d.s})}catch(x){notify(x.message)}refresh()};
(async function loop(){await refresh();setTimeout(loop,4000)})();
if(document.body.dataset.role!=='cashier'){
  const low=async()=>{try{const l=await api('kitchen',null,{action:'low_stock'});$('#low').textContent=l.length?'Low stock: '+l.map(i=>i.ingredient_name).join(', '):''}catch(e){$('#low').textContent='Low stock check failed: '+e.message}};
  low(); setInterval(low,60000);
}
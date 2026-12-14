let data=store.get('menu',{items:[],discounts:[]}), cart=[], cat='', id=null;
const get=(action,p={})=>api('pos',null,{action,...p});
async function load(){
  try{await session();
    const [items,discounts]=await Promise.all([get('menu'),get('discounts')]);
    await Promise.all(items.map(async i=>i.addons=await get('addons',{item_id:i.item_id})));
    store.set('menu',data={items,discounts});
  }catch(e){}
  $('#disc').innerHTML='<option value="">No discount</option>'+data.discounts.map(d=>`<option value="${d.discount_id}">${esc(d.discount_name)}</option>`).join('');
  menu();draw();status();sync();
}
function menu(){
  $('#cats').innerHTML=['',...new Set(data.items.map(i=>i.category_name))].map(c=>`<button data-c="${esc(c)}" aria-pressed="${c===cat}">${esc(c||'All')}</button>`).join('');
  $('#menu').innerHTML=data.items.map((i,n)=>cat&&i.category_name!==cat?'':`<button data-n="${n}" ${[false,'f'].includes(i.is_available)?'disabled':''}><img src="assets/${encodeURIComponent(i.item_name+' photo.png')}" alt="" data-l="${esc(i.item_name[0])}" onerror="this.replaceWith(Object.assign(document.createElement('i'),{textContent:this.dataset.l}))">${qty(i.item_id)}<b>${esc(i.item_name)}</b><span class="price">${peso(i.price)}</span></button>`).join('');
}
$('#cats').onclick=e=>{if(e.target.dataset.c!=null){cat=e.target.dataset.c;menu()}};
function modal(html,ok,label='Confirm',cancel='Close'){
  dlg.innerHTML=`<form method="dialog">${html}<menu>${cancel?`<button type="button" onclick="dlg.close('')">${cancel}</button>`:''}<button value="ok" class="primary">${label}</button></menu></form>`;
  dlg.returnValue='';dlg.oninput=dlg.onclick=null;dlg.onclose=()=>dlg.returnValue&&ok(new FormData(dlg.firstChild));dlg.showModal();
}
$('#menu').onclick=e=>{const b=e.target.closest('[data-n]');if(!b)return;const i=data.items[b.dataset.n];
  modal(`<h2>${esc(i.item_name)}</h2><div class="chips">${(i.addons||[]).map(a=>`<label class="chip"><input type="checkbox" name="a" value="${a.addon_id}" data-p="${a.price}"><span>${esc(a.addon_name)} +${peso(a.price)}</span></label>`).join('')}</div><input name="note" maxlength="200" placeholder="Customization, e.g. less sugar"><div class="step"><button type="button" data-st="-1" aria-label="Less">−</button><input name="qty" type="number" min="1" value="1"><button type="button" data-st="1" aria-label="More">+</button></div>`,f=>{
    const addons=(i.addons||[]).filter(a=>f.getAll('a').includes(String(a.addon_id)));
    cart.push({item_id:i.item_id,name:i.item_name,quantity:Math.max(1,+f.get('qty')|0),customization:f.get('note'),addons,price:+i.price+addons.reduce((s,a)=>s+ +a.price,0)});
    changed();
  },'Add to order');
  const upd=()=>{let p=+i.price;dlg.querySelectorAll('[name=a]:checked').forEach(c=>p+=+c.dataset.p);p*=Math.max(1,+dlg.querySelector('[name=qty]').value|0);dlg.querySelector('.primary').textContent='Add · '+peso(p)};
  dlg.oninput=upd;dlg.onclick=e=>{const s=e.target.dataset.st;if(s){const q=dlg.querySelector('[name=qty]');q.value=Math.max(1,+q.value+ +s);upd()}};upd();
};
function total(){
  const sub=cart.reduce((s,l)=>s+l.price*l.quantity,0), d=data.discounts.find(d=>d.discount_id==$('#disc').value);
  const off=!d?0:d.discount_type==='percent'?sub*d.discount_value/100:Math.min(sub,+d.discount_value);
  return Math.round((sub-off)*100)/100;
}
function changed(){id=null;menu();draw()}
function qty(i){const n=cart.reduce((s,l)=>s+(l.item_id===i?l.quantity:0),0);return n?`<em>${n}</em>`:''}
function draw(){
  $('#cart').innerHTML=cart.map((l,n)=>`<li><span>${esc(l.name)}<small>${esc([...l.addons.map(a=>a.addon_name),l.customization].filter(Boolean).join(' · '))}</small></span><button data-n="${n}" data-d="-1" aria-label="Less">−</button>${l.quantity}<button data-n="${n}" data-d="1" aria-label="More">+</button><span>${peso(l.price*l.quantity)}</span></li>`).join('')||'<li>Tap an item to start an order.</li>';
  $('#pay').textContent='Pay '+peso(total());
  $('#total').textContent=peso(total());
  const cash=$('#method').value==='cash';$('#paid').hidden=!cash;$('#ref').hidden=cash;
  const c=$('#paid').value-total();$('#change').textContent=cash&&c>=0&&cart.length?'Change '+peso(c):'';
}
$('#cart').onclick=e=>{const d=e.target.dataset;if(!d.d)return;cart[d.n].quantity+=+d.d;if(!cart[d.n].quantity)cart.splice(d.n,1);changed()};
$('#clear').onclick=()=>{cart=[];changed()};
for(const el of [$('#type'),$('#method')]){
  const set=v=>{el.value=v;for(const b of el.querySelectorAll('[data-v]'))b.setAttribute('aria-pressed',b.dataset.v===v)};
  el.onclick=e=>{if(e.target.dataset.v){set(e.target.dataset.v);el.onchange?.()}};
  set(el.querySelector('[data-v]').dataset.v);
}
$('#disc').onchange=$('#method').onchange=$('#type').onchange=changed;$('#paid').oninput=draw;
$('#pay').onclick=async()=>{
  const method=$('#method').value, paid=method==='cash'?+$('#paid').value:total();
  if(!cart.length||paid<total()) return notify('Add items and enter enough payment.');
  const o={client_uuid:id??=uuid(),order_type:$('#type').value,discount_id:$('#disc').value||null,amount_paid:paid,
    items:cart.map(l=>({item_id:l.item_id,quantity:l.quantity,customization:l.customization,addons:l.addons.map(a=>({addon_id:a.addon_id,quantity:1}))}))};
  $('#pay').disabled=true;
  try{
    const [r]=await api('pos',{action:'create',...o,payment_method:method,provider_ref:$('#ref').value||null});
    modal(`<h2>Order saved</h2><p>Change ${peso(r.p_change)}</p><a class="btn" href="receipt.php?order_id=${r.p_order_id}" target="_blank">Print receipt</a>`,()=>{},'Done',null);done();
  }catch(e){
    if(e.status) notify(e.message);
    else if(method!=='cash') notify('No connection. Only cash works offline.');
    else{queueOrder({...o,created_at:new Date().toISOString()});toast(`Saved on this tablet. Change ${peso(paid-total())}. Tell the kitchen.`,7000);done()}
  }
  $('#pay').disabled=false;status();
};
function done(){cart=[];$('#paid').value=$('#ref').value='';$('#disc').value='';changed()}
$('#voidBtn').onclick=async()=>{try{
  const d=new Date().toLocaleDateString('en-CA'), list=await get('orders',{from:d,to:d});
  const open=list.filter(o=>['pending','preparing','ready'].includes(o.status));
  modal(`<h2>Void an order</h2><select name="o" required>${open.map(o=>`<option value="${o.order_id}">${esc(o.order_no)} (${o.status})</option>`).join('')}</select><input name="r" required placeholder="Reason">`,
    f=>api('pos',{action:'void',order_id:f.get('o'),reason:f.get('r')}).then(()=>toast('Order voided.'),e=>notify(e.message)));
}catch(e){notify(e.message)}};
$('#cashBtn').onclick=async()=>{try{
  if(store.get('queue',[]).length) return notify('Sync offline orders before the cash report.');
  const [r]=await get('cash_expected');
  modal(`<h2>End of day cash</h2><p>Expected ${peso(r.expected_cash)}</p><input name="c" type="number" min="0" step="0.01" required placeholder="Counted cash">`,
    f=>api('pos',{action:'cash_report',actual_cash:f.get('c')}).then(()=>toast('Saved. Difference '+peso(f.get('c')-r.expected_cash),6000),e=>notify(e.message)));
}catch(e){notify(e.message)}};
function status(){const n=store.get('queue',[]).length;$('#net').textContent=(navigator.onLine?'Online':'Offline')+(n?`, ${n} waiting to sync`:'')}
addEventListener('online',status);addEventListener('offline',status);document.addEventListener('synced',status);
setInterval(sync,15000);load();



$('#receiptBtn').onclick=async()=>{try{
  const d=new Date().toLocaleDateString('en-CA'), list=await get('orders',{from:d,to:d});
  modal(`<h2>Today's receipts</h2>${list.map(o=>`<a href="receipt.php?order_id=${o.order_id}" target="_blank">${esc(o.order_no)} ${peso(o.total_amount)}</a>`).join('')||'<p>No orders yet.</p>'}`,()=>{});
}catch(e){notify(e.message)}};
navigator.serviceWorker?.register('sw.js');
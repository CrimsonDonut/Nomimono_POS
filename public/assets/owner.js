const T={
  Dashboard:{reports:['profit','low_stock','best_sellers','by_category','by_type','by_payment','by_hour']},
  Reports:{reports:['sales','addon_sales','voided','cash_reports','variance','item_cost','audit']},
  Menu:{list:'menu',add:['menu_create','category_id item_name price'],
    rows:[['Edit','menu_update','category_id item_name price is_available'],['Delete','menu_delete','']]},
  'Add-ons':{list:'addons',add:['addon_create','category_id addon_name price ingredient_id? qty_used',{qty_used:0}],
    rows:[['Edit','addon_update','price is_available']]},
  Recipes:{list:'recipe',pick:true,add:['recipe_set','ingredient_id qty_used'],
    rows:[['Change','recipe_set','qty_used'],['Remove','recipe_remove','']]},
  Stock:{list:'ingredients',add:['ingredient_create','name unit stock_qty reorder_level cost_per_unit'],
    rows:[['Stock in','stock_in','quantity unit_cost supplier?'],['Waste','waste','quantity cause'],['Count','count','actual_qty'],['Edit','ingredient_update','reorder_level cost_per_unit']]},
  Discounts:{list:'discounts',add:['discount_create','name type value'],
    rows:[['Edit','discount_update','name value is_active'],['Delete','discount_delete','']]},
  Expenses:{list:'expenses',add:['expense_create','category description? amount expense_date?'],rows:[['Delete','expense_delete','']]},
  Staff:{list:'users',add:['user_create','full_name username password role'],rows:[['Deactivate','user_deactivate','']]},
  Orders:{}
};
const yesNo=[['true','Yes'],['false','No']];
const opts={type:[['percent','Percent'],['fixed','Fixed amount']],role:[['cashier','Cashier'],['kitchen','Kitchen'],['owner','Owner']],is_available:yesNo,is_active:yesNo};
const today=new Date().toLocaleDateString('en-CA');
$('#from').value=today.slice(0,8)+'01'; $('#to').value=today;
let tab='Dashboard', picked, cur, L={};
const get=(action,p={})=>api('owner',null,{action,...p});
const label=k=>k.replace(/_id$/,'').replace(/_/g,' ');

async function lookups(){
  const [c,i,m]=await Promise.all([api('pos',null,{action:'categories'}),get('ingredients'),get('menu')]);
  L={category_id:c.map(x=>[x.category_id,x.category_name]),ingredient_id:i.map(x=>[x.ingredient_id,`${x.ingredient_name} (${x.unit})`]),item_id:m.map(x=>[x.item_id,x.item_name])};
}
function cell(k,v){
  const match=L[k]?.find(o=>o[0]==v); if(match) return match[1];
  if(typeof v==='boolean') return v?'Yes':'No';
  v=String(v??'');
  if(/^-?\d+\.\d+$/.test(v)) return (+v).toLocaleString('en-PH',{maximumFractionDigits:2});
  return /^\d{4}-\d\d-\d\d \d/.test(v)?v.slice(0,16):v;
}
function table(d,acts=[]){
  if(!d.length) return '<p>Nothing to show.</p>';
  const cols=Object.keys(d[0]).filter(k=>!/_id$|^created_by$/.test(k)||k==='category_id'||(k==='ingredient_id'&&!('ingredient_name' in d[0])));
  return `<div class="scroll"><table><tr>${cols.map(k=>`<th>${esc(label(k))}</th>`).join('')}${acts.length?'<th></th>':''}</tr>${d.map((r,i)=>
    `<tr>${cols.map(k=>`<td>${k==='status'&&/stock$/.test(r[k])?`<span class="tag ${r[k]==='Low stock'?'low':''}">${esc(r[k])}</span>`:esc(cell(k,r[k]))}</td>`).join('')}${acts.length?`<td>${acts.map((a,j)=>`<button class="${/^(Delete|Deactivate|Remove)$/.test(a[0])?'danger':''}" data-r="${i}" data-a="${j}">${a[0]}</button>`).join('')}</td>`:''}</tr>`).join('')}</table></div>`;
}
const groups=[['dashboard',['Dashboard','Reports','Expenses','Staff','Orders']],['local_cafe',['Menu','Add-ons','Recipes','Discounts']],['inventory_2',['Stock']]];
let lowOnly=false;
async function dashboard(q){
  const [p,sales,best,exp]=await Promise.all([get('profit',q),get('sales',q),get('best_sellers',{...q,limit:5}),get('expenses',q)]);
  const k=p[0], pct=v=>k.total_sales>0?(v/k.total_sales*100).toFixed(1)+'% of sales':'';
  const kpi=(t,v,n='')=>`<div class="card">${t}<b class="${v<0?'neg':''}">${peso(v)}</b><small>${n}</small></div>`;
  const max=(d,f)=>Math.max(1,...d.map(x=>+x[f]));
  cur={t:{add:T.Expenses.add},base:{},data:[sales],names:['sales']};
  return `<div class="title"><div><h1>Owner analytics</h1><small>${q.from} to ${q.to}</small></div><button class="primary" data-csv="0">Export report</button></div>
  <div class="kpis">${kpi('Sales',k.total_sales)}${kpi('Food cost',k.food_cost,pct(k.food_cost))}${kpi('Expenses',k.total_expenses)}${kpi('Net profit',k.net_profit,pct(k.net_profit))}</div>
  <div class="card"><h2>Daily sales</h2><small id="cv">Tap a bar for that day · peak ${peso(max(sales,'total_sales'))}</small><div class="chart">${sales.map(d=>`<i style="height:${d.total_sales/max(sales,'total_sales')*100}%" title="${d.sales_date}: ${peso(d.total_sales)}"></i>`).join('')}</div><div class="axis"><span>${sales[0]?.sales_date??''}</span><span>${sales.at(-1)?.sales_date??''}</span></div></div>
  <div class="two"><div class="scroll"><h2>Recent expenses</h2><button data-add>+ Record expense</button>${table(exp.slice(0,5))}</div>
  <div class="card"><h2>Top-selling items</h2>${best.map(x=>`<p>${esc(x.item_name)} · ${x.units_sold} sold<meter max="${max(best,'units_sold')}" value="${x.units_sold}"></meter></p>`).join('')}</div></div>`;
}
let ordPage=1, ordTotal=null;
const PER=100, fmt=n=>n.toLocaleString('en-PH');
async function orders(){
  if(ordTotal===null) ordTotal=+(await get('orders_count'))[0].total;
  const pages=Math.max(1,Math.ceil(ordTotal/PER));
  ordPage=Math.min(Math.max(1,ordPage),pages);
  const rows=await get('orders_page',{limit:PER,offset:(ordPage-1)*PER});
  const from=ordTotal?(ordPage-1)*PER+1:0, to=ordTotal?from+rows.length-1:0;
  const nav=`<div class="pager"><button data-pg="1" ${ordPage<=1?'disabled':''}>« First</button><button data-pg="${ordPage-1}" ${ordPage<=1?'disabled':''}>‹ Prev</button><span>Page <input class="go" type="number" min="1" max="${pages}" value="${ordPage}" aria-label="Go to page"> of ${fmt(pages)}</span><button data-pg="${ordPage+1}" ${ordPage>=pages?'disabled':''}>Next ›</button><button data-pg="${pages}" ${ordPage>=pages?'disabled':''}>Last »</button></div>`;
  cur={t:{},base:{},data:[rows],names:['orders_page_'+ordPage]};
  return `<div class="title"><div><h1>Orders</h1><small>Showing ${fmt(from)}–${fmt(to)} of ${fmt(ordTotal)} · newest first</small></div><button data-csv="0">Export this page</button></div>${nav}${table(rows)}${nav}`;
}
async function show(){
  tab=T[decodeURIComponent(location.hash.slice(1))]?decodeURIComponent(location.hash.slice(1)):'Dashboard';
  if(tab!=='Orders') ordTotal=null;
  const t=T[tab], view=$('#view'), [icon,tabs]=groups.find(g=>g[1].includes(tab));
  document.querySelectorAll('.rail a').forEach(a=>a.classList.toggle('on',a.dataset.i===icon));
  $('#tabs').innerHTML=tabs.map(n=>`<button data-tab="${n}" aria-pressed="${n===tab}">${n}</button>`).join('');
  $('#filters').hidden=!['Dashboard','Reports','Expenses'].includes(tab);
  const q={from:$('#from').value,to:$('#to').value};
  try{
    if(tab==='Dashboard'){view.innerHTML=await dashboard(q);return}
    if(tab==='Orders'){view.innerHTML=await orders();return}
    await lookups();
    if(t.pick) picked??=L.item_id[0]?.[0];
    const base=t.pick?{item_id:picked}:{}, names=t.reports||[t.list];
    const data=await Promise.all(names.map(n=>get(n,{...q,...base})));
    if(tab==='Menu'){const c=await get('item_cost');data[0].forEach(r=>r.recipe_cost=c.find(x=>x.item_name===r.item_name)?.food_cost)}
    if(tab==='Stock'){data[0].forEach(r=>r.status=+r.stock_qty<=+r.reorder_level?'Low stock':'In stock');if(lowOnly)data[0]=data[0].filter(r=>r.status==='Low stock')}
    cur={t,base,data,names};
    view.innerHTML=`<div class="title"><h1>${tab}</h1>${t.add?'<button class="primary" data-add>Add</button>':''}</div>`
      +(t.pick?`<label>Menu item<select id="pick">${L.item_id.map(([v,n])=>`<option value="${v}"${v==picked?' selected':''}>${esc(n)}</option>`).join('')}</select></label>`:'')
      +(t.list?'<input type="search" id="find" placeholder="Search…" aria-label="Search">':'')
      +(tab==='Stock'?`<div class="pills"><button data-low="" aria-pressed="${!lowOnly}">All stock</button><button data-low="1" aria-pressed="${lowOnly}">Low stock</button></div>`:'')
      +names.map((n,i)=>`<div class="scroll">${t.reports?`<h2>${esc(label(n))}</h2>`:''}<button data-csv="${i}">Export CSV</button>${table(data[i],t.rows)}</div>`).join('');
  }catch(e){view.innerHTML=`<p>${esc(e.message)}</p>`}
}
function form(title,action,fields,row){
  const html=fields.split(' ').filter(Boolean).map(f=>{
    const k=f.replace('?',''), req=f.endsWith('?')?'':'required', o=L[k]||opts[k], v=row[k]??row['discount_'+k]??'';
    const type=k==='password'?'type="password" minlength="8"':k==='expense_date'?'type="date"':/price|value|qty|quantity|cost|amount|level/.test(k)?'type="number" step="any" min="0"':'';
    const input=o?`<select name="${k}" ${req}>${req?'':'<option value="">None</option>'}${o.map(([a,b])=>`<option value="${a}"${String(a)===String(v)?' selected':''}>${esc(b)}</option>`).join('')}</select>`
      :`<input name="${k}" value="${esc(v)}" ${req} ${type}>`;
    return `<label>${label(k)}${input}</label>`;
  }).join('');
  dlg.innerHTML=`<form method="dialog"><h2>${title}</h2>${html||'<p>Are you sure?</p>'}<menu><button type="button" onclick="dlg.close('')">Cancel</button><button value="ok" class="primary">Confirm</button></menu></form>`;
  dlg.returnValue='';
  dlg.onclose=async()=>{
    if(!dlg.returnValue) return;
    try{await api('owner',{...row,...Object.fromEntries(new FormData(dlg.firstChild)),action});show()}catch(e){notify(e.message)}
  };
  dlg.showModal();
}
function csv(name,d){
  if(!d.length) return;
  const q=v=>{let s=String(v??'');if(/^[=+\-@]/.test(s)&&isNaN(s))s="'"+s;return `"${s.replace(/"/g,'""')}"`};
  const a=document.createElement('a');
  a.href=URL.createObjectURL(new Blob(['\ufeff'+[Object.keys(d[0]),...d.map(Object.values)].map(r=>r.map(q).join(',')).join('\r\n')],{type:'text/csv'}));
  a.download=name+'.csv'; a.click();
}
$('#tabs').onclick=e=>{if(e.target.dataset.tab)location.hash=e.target.dataset.tab};
onhashchange=show;
$('#view').oninput=e=>{if(e.target.id==='find')$('#view').querySelectorAll('tr').forEach((r,i)=>r.hidden=i>0&&!r.textContent.toLowerCase().includes(e.target.value.toLowerCase()))};
$('#from').onchange=$('#to').onchange=show;
$('#view').onchange=e=>{if(e.target.id==='pick'){picked=e.target.value;show()}else if(e.target.matches('.go')){ordPage=+e.target.value||1;show()}};
$('#view').onclick=e=>{
  if(e.target.matches('.chart i')){$('#cv').textContent=e.target.title;e.target.parentNode.querySelectorAll('i').forEach(x=>x.classList.toggle('sel',x===e.target));return}
  const d=e.target.dataset; if('pg' in d){ordPage=+d.pg;show();return}
  if(!cur) return;
  const {t,base,data,names}=cur;
  if('low' in d){lowOnly=!!d.low;show()}
  else if('add' in d) form('Add',t.add[0],t.add[1],{...base,...t.add[2]});
  else if(d.a){const [title,action,fields]=t.rows[d.a];form(title,action,fields,data[0][d.r])}
  else if(d.csv) csv(names[d.csv],data[d.csv]);
};
show();
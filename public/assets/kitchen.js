const next={pending:['preparing','Start preparing'],preparing:['ready','Mark ready'],ready:['completed','Complete']};
async function refresh(){try{
  const q=await api('kitchen',null,{action:'queue'});
  $('#orders').innerHTML=q.map(o=>`<article class="card ${o.status}"><h2>${esc(o.order_no)}</h2><p>${o.order_type==='takeout'?'Takeout':'Dine in'}, ${o.status}</p><ul>${String(o.items||'').split('; ').map(i=>`<li>${esc(i)}</li>`).join('')}</ul><button class="primary" data-id="${o.order_id}" data-s="${next[o.status][0]}">${next[o.status][1]}</button></article>`).join('')||'<p>No open orders.</p>';
  $('#net').textContent='';
}catch(e){$('#net').textContent='Not updating: '+e.message}}
$('#orders').onclick=async e=>{const d=e.target.dataset;if(!d.id)return;e.target.disabled=true;
  try{await api('kitchen',{action:'status',order_id:d.id,status:d.s})}catch(x){alert(x.message)}refresh()};
(async function loop(){await refresh();setTimeout(loop,4000)})();

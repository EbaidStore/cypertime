'use strict';
const pass = location.hash.slice(1);
const status = document.querySelector('#status');
const items = document.querySelector('#items');
async function request(data) {
  const r = await fetch('/api/cafe/guest', {method:'POST', credentials:'omit', cache:'no-store', headers:{'Content-Type':'application/json'}, body:JSON.stringify({pass,...data})});
  const result = await r.json();
  if (!r.ok) throw Error(result.error || 'الطلب ماكملش');
  return result;
}
function key(){
  const a=crypto.getRandomValues(new Uint8Array(16));a[6]=(a[6]&15)|64;a[8]=(a[8]&63)|128;
  const v=Array.from(a,x=>x.toString(16).padStart(2,'0')).join('');
  return `${v.slice(0,8)}-${v.slice(8,12)}-${v.slice(12,16)}-${v.slice(16,20)}-${v.slice(20)}`;
}
let tick;
let refresh;
function player(data){
  if(!data)return;
  document.querySelector('#player').hidden=false;
  document.querySelector('#device').textContent=data.device||'الجلسة';
  const updated=performance.now();
  const draw=()=>{const left=Math.max(0,data.remainingSeconds-(data.paused?0:Math.floor((performance.now()-updated)/1000)));document.querySelector('#clock').textContent=`${Math.floor(left/60)}:${String(left%60).padStart(2,'0')}`;};
  window.clearInterval(tick); draw();tick=window.setInterval(draw,250);
  document.querySelector('#bill').textContent=`${data.paused?'موقوف مؤقتاً · ':''}الفاتورة الحالية: ${Number(data.bill).toFixed(2)} ج.م`;
}
(async()=>{
  try {
    const initial=await request({});const rows=initial.items;player(initial.player);
    refresh=window.setInterval(async()=>{try{player((await request({})).player);}catch(e){window.clearInterval(tick);document.querySelector('#bill').textContent=e instanceof TypeError?'آخر رقم متاح، الاتصال قطع.':'الجلسة أو الرابط انتهى.';if(!(e instanceof TypeError)){items.replaceChildren();window.clearInterval(refresh);}}},12000);
    status.textContent=rows.length?'':'مفيش أصناف متاحة دلوقتي.';
    for(const item of rows){
      const row=document.createElement('article'), copy=document.createElement('div'), name=document.createElement('strong'), price=document.createElement('small');
      name.textContent=item.name;price.textContent=`${Number(item.price).toFixed(2)} ج.م`;copy.append(name,price);
      const qty=document.createElement('select');qty.setAttribute('aria-label',`عدد ${item.name}`);
      for(let n=1;n<=5;n++)qty.add(new Option(String(n),String(n)));
      const button=document.createElement('button');button.textContent='اطلب';let pending=null;
      button.addEventListener('click',async()=>{
        button.disabled=true;qty.disabled=true;
        pending ||= {requestId:key(),menuItemId:item.id,qty:Number(qty.value)};
        try {await request(pending);pending=null;status.textContent='طلبك وصل للكاشير ومستني الموافقة.';button.textContent='اطلب تاني';qty.disabled=false;}
        catch(e){if(e instanceof TypeError){status.textContent='الاتصال قطع. اضغط إعادة المحاولة لنفس الطلب.';button.textContent='إعادة المحاولة';}
          else {status.textContent=e.message;pending=null;qty.disabled=false;button.textContent='اطلب';}}
        finally{button.disabled=false;}
      });
      row.append(copy,qty,button);items.append(row);
    }
  }catch(e){status.textContent=e instanceof TypeError ? 'مش قادرين نوصل للسيرفر. اتأكد إنك على شبكة المحل.' : e.message;}
})();

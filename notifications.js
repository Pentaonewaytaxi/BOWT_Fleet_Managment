(function(){
let timer=null,seen=new Set(),booted=false;
function banner(title,body){
 let el=document.getElementById('bowtLiveNotice');
 if(!el){el=document.createElement('div');el.id='bowtLiveNotice';el.style.cssText='position:fixed;right:18px;bottom:18px;z-index:9999;max-width:min(390px,calc(100vw - 36px));padding:14px 16px;border:1px solid #4a8b99;border-radius:14px;background:#10283a;color:#eaf7ff;box-shadow:0 18px 55px #0008;font:12px Manrope,system-ui;';document.body.append(el)}
 el.innerHTML='<b style="display:block;color:#5ce4ed;margin-bottom:5px">'+esc(title)+'</b><span>'+esc(body)+'</span><button id="bowtNoticeClose" style="float:right;margin-left:12px;border:0;background:transparent;color:#9fb7c9">✕</button>';
 document.getElementById('bowtNoticeClose').onclick=()=>el.remove();
 setTimeout(()=>el?.remove(),9000);
}
async function poll(){
 try{
  const rows=await request('/rest/v1/user_notifications?select=id,notification_type,title,body,booking_id,created_at&read_at=is.null&order=created_at.desc&limit=20');
  if(!booted){rows.forEach(r=>seen.add(r.id));booted=true;return}
  for(const n of rows){if(seen.has(n.id))continue;seen.add(n.id);banner(n.title,n.body);
   if('Notification' in window&&Notification.permission==='granted'){
    const show=async()=>{try{const reg=await navigator.serviceWorker?.ready;if(reg?.showNotification)await reg.showNotification(n.title,{body:n.body,tag:n.id,icon:'./assets/bowt-icon.svg',data:{booking_id:n.booking_id}});else new Notification(n.title,{body:n.body})}catch{}};
    show();
   }
  }
 }catch{}
}
window.startBOWTNotifications=function(){
 if(timer)clearInterval(timer);
 const addPermissionButton=()=>{
  const actions=document.querySelector('.topbar .actions');if(!actions||document.getElementById('bowtEnableAlerts'))return;
  const b=document.createElement('button');b.id='bowtEnableAlerts';b.className='btn secondary';b.textContent='Enable alerts';
  b.onclick=async()=>{if(!('Notification' in window)){banner('Alerts unavailable','This browser does not support notifications.');return}const p=await Notification.requestPermission();b.textContent=p==='granted'?'Alerts enabled':'Alerts blocked';if(p==='granted')banner('BOWT alerts enabled','New booking assignments can now show browser notifications while the app is open.')};
  actions.prepend(b);
 };
 addPermissionButton();poll();timer=setInterval(()=>{addPermissionButton();poll()},10000);
};
})();
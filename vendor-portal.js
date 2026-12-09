(function(){
const money=v=>'₹'+Number(v||0).toLocaleString('en-IN',{maximumFractionDigits:2});
const date=v=>v?new Date(v).toLocaleString('en-IN',{dateStyle:'medium',timeStyle:'short'}):'—';
let vendorState={user:null,vendor:null,tab:'offers',timer:null,bookings:[],drivers:[],vehicles:[],notifications:[]};
function shell(title,sub,body,active){
  const items=[['offers','▣','Booking Offers'],['fleet','🚘','My Vehicles'],['drivers','♙','My Drivers'],['statements','₹','Settlements'],['profile','◉','Profile']];
  $('#app').innerHTML='<div class="shell"><header class="topbar"><div class="brand"><div class="brandmark">B</div><div><h1>BOWT Partner Network</h1><div class="muted">Vendor Workspace · '+esc(vendorState.vendor?.name||'Partner')+'</div></div></div><div class="actions"><span class="pill">VENDOR ACCOUNT</span><button class="btn secondary" id="vendorRefresh">Refresh</button><button class="btn secondary" id="vendorLogout">Logout</button></div></header><div class="admin-layout"><nav class="side-menu"><div class="side-menu-title">PARTNER OPERATIONS</div>'+items.map(x=>'<button type="button" data-vtab="'+x[0]+'" class="'+(active===x[0]?'active':'')+'"><span style="margin-right:8px">'+x[1]+'</span>'+x[2]+'</button>').join('')+'</nav><main class="admin-main"><div class="panel"><div class="panelhead"><div><h2>'+title+'</h2><div class="muted">'+sub+'</div></div><span class="pill">BOWT VERIFIED FLOW</span></div><div id="alert" class="alert hidden"></div>'+body+'</div><div class="panel"><div class="panelhead"><div><h2>Notifications</h2><div class="muted">Booking offers and account updates</div></div><span class="pill" id="vendorUnread">Live inbox</span></div><div id="vendorNotifications" class="recent"></div></div></main></div></div>';
  $$('[data-vtab]').forEach(b=>b.onclick=()=>{vendorState.tab=b.dataset.vtab;renderTab()});
  $('#vendorLogout').onclick=()=>{if(vendorState.timer)clearInterval(vendorState.timer);clearSession();renderLogin()};
  $('#vendorRefresh').onclick=()=>renderTab();
  loadNotifications();
}
async function loadNotifications(){
 try{
  const rows=await request('/rest/v1/user_notifications?select=id,notification_type,title,body,booking_id,read_at,created_at&order=created_at.desc&limit=15');
  vendorState.notifications=rows;
  const box=$('#vendorNotifications');if(!box)return;
  const unread=rows.filter(x=>!x.read_at).length;
  $('#vendorUnread').textContent=unread?unread+' unread':'All caught up';
  box.innerHTML=rows.length?rows.map(n=>'<div class="recentrow"><div><b>'+esc(n.title)+'</b><div class="muted">'+esc(n.body)+'</div><small class="muted">'+date(n.created_at)+'</small></div>'+(n.read_at?'':'<button class="btn secondary" data-read="'+n.id+'">Mark read</button>')+'</div>').join(''):'<div class="empty-state">No notifications yet. New vendor offers appear here.</div>';
  $$('[data-read]').forEach(b=>b.onclick=async()=>{try{await request('/rest/v1/user_notifications?id=eq.'+b.dataset.read,{method:'PATCH',body:JSON.stringify({read_at:new Date().toISOString()})});loadNotifications()}catch(e){showAlert(e.message)}});
 }catch(e){const box=$('#vendorNotifications');if(box)box.textContent='Notifications could not be loaded: '+e.message}
}
async function loadVendorData(){
 const id=vendorState.vendor.id;
 const [bookings,drivers,vehicles]=await Promise.all([
  request('/rest/v1/bookings?select=id,booking_code,service_type,pickup_at,pickup_city,pickup_location,drop_city,drop_location,customer_name,customer_mobile,status,vendor_acceptance_status,assigned_driver_id,assigned_vendor_vehicle_id,supplier_payable,estimated_income&assigned_vendor_id=eq.'+id+'&order=pickup_at.desc&limit=250'),
  request('/rest/v1/profiles?select=user_id,full_name,mobile,registration_status,is_active,driving_license_expiry&vendor_id=eq.'+id+'&role=eq.driver&order=full_name.asc'),
  request('/rest/v1/vehicles?select=id,vehicle_name,vehicle_number,vehicle_type,is_active,approval_status,insurance_expiry,permit_expiry&vendor_id=eq.'+id+'&order=vehicle_name.asc')
 ]);
 vendorState.bookings=bookings;vendorState.drivers=drivers;vendorState.vehicles=vehicles;
}
async function renderOffers(){
 await loadVendorData();
 const body='<div class="stats"><div class="stat"><span>NEW OFFERS</span><b>'+vendorState.bookings.filter(b=>b.vendor_acceptance_status==='pending'||b.vendor_acceptance_status==='not_offered').length+'</b></div><div class="stat"><span>ACTIVE TRIPS</span><b>'+vendorState.bookings.filter(b=>['assigned','accepted','arrived','started'].includes(b.status)).length+'</b></div><div class="stat"><span>APPROVED DRIVERS</span><b>'+vendorState.drivers.filter(d=>d.is_active&&d.registration_status==='approved').length+'</b></div><div class="stat"><span>APPROVED VEHICLES</span><b>'+vendorState.vehicles.filter(v=>v.is_active&&v.approval_status==='approved').length+'</b></div></div><div class="tablewrap"><table class="data-table"><thead><tr><th>BOOKING</th><th>ROUTE / CUSTOMER</th><th>PICKUP</th><th>STATUS</th><th>ASSIGNMENT</th></tr></thead><tbody>'+vendorState.bookings.map(b=>{
 const drivers=vendorState.drivers.filter(d=>d.is_active&&d.registration_status==='approved');
 const vehicles=vendorState.vehicles.filter(v=>v.is_active&&v.approval_status==='approved');
 const pending=['pending','not_offered'].includes(b.vendor_acceptance_status)&&!['completed','cancelled'].includes(b.status);
 const route=(b.pickup_city||b.pickup_location||'Pickup')+' → '+(b.drop_city||b.drop_location||'Destination');
 const assignment=pending&&drivers.length&&vehicles.length?
 '<div class="vendor-assign"><select data-driver="'+b.id+'">'+drivers.map(d=>'<option value="'+d.user_id+'">'+esc(d.full_name)+'</option>').join('')+'</select><select data-vehicle="'+b.id+'">'+vehicles.map(v=>'<option value="'+v.id+'">'+esc(v.vehicle_name)+' · '+esc(v.vehicle_number)+'</option>').join('')+'</select><button class="btn" data-assign="'+b.id+'">Accept & Assign</button><button class="btn secondary" data-reject="'+b.id+'">Decline</button></div>':
 pending?'<span class="notice">Admin approval of at least one driver and vehicle is required before assignment.</span>':'<span class="pill">'+esc(b.vendor_acceptance_status||b.status)+'</span>';
 return '<tr><td><b>'+esc(b.booking_code)+'</b><div class="muted">'+esc(b.service_type.replaceAll('_',' '))+'</div></td><td>'+esc(route)+'<div class="muted">'+esc(b.customer_name||'')+'</div></td><td>'+date(b.pickup_at)+'</td><td><span class="pill">'+esc(b.status)+'</span></td><td>'+assignment+'</td></tr>'
 }).join('')+'</tbody></table></div>';
 shell('Booking Offers & Dispatch','Accept a booking and assign one of your approved drivers and vehicles.',body,'offers');
 $$('[data-assign]').forEach(btn=>btn.onclick=async()=>{const id=btn.dataset.assign,driver=$('[data-driver="'+id+'"]').value,vehicle=$('[data-vehicle="'+id+'"]').value;btn.disabled=true;try{const r=await request('/rest/v1/rpc/vendor_assign_booking',{method:'POST',body:JSON.stringify({p_booking_id:id,p_driver_id:driver,p_vehicle_id:vehicle})});showAlert('Booking accepted and assigned: '+(r.booking_code||id),'success');await renderOffers()}catch(e){showAlert(e.message)}finally{btn.disabled=false}});
 $$('[data-reject]').forEach(btn=>btn.onclick=async()=>{if(!confirm('Decline this booking offer?'))return;try{await request('/rest/v1/bookings?id=eq.'+btn.dataset.reject,{method:'PATCH',body:JSON.stringify({vendor_acceptance_status:'rejected',status:'booked'})});showAlert('Booking offer declined.','success');await renderOffers()}catch(e){showAlert(e.message)}});
}
async function renderFleet(){
 await loadVendorData();
 const body='<div class="grid"><div class="panel"><h3>Register a vehicle</h3><form id="vendorVehicleForm" class="stack"><label>Vehicle name<input name="vehicle_name" required placeholder="Swift Dzire"></label><label>Registration number<input name="vehicle_number" required placeholder="GJ01AB1234"></label><label>Vehicle type<select name="vehicle_type"><option>Sedan</option><option>SUV</option><option>Hatchback</option><option>Tempo Traveller</option></select></label><label>RC number<input name="rc_number"></label><label>Insurance expiry<input type="date" name="insurance_expiry"></label><label>Permit expiry<input type="date" name="permit_expiry"></label><label>RC document<input type="file" name="rc_file" accept="image/jpeg,image/png,application/pdf" required></label><label>Insurance document<input type="file" name="insurance_file" accept="image/jpeg,image/png,application/pdf" required></label><label>Permit document<input type="file" name="permit_file" accept="image/jpeg,image/png,application/pdf" required></label><button class="btn">Submit vehicle with documents</button></form></div><div class="panel"><h3>My registered vehicles</h3><div class="tablewrap"><table class="data-table"><thead><tr><th>VEHICLE</th><th>TYPE</th><th>APPROVAL</th></tr></thead><tbody>'+vendorState.vehicles.map(v=>'<tr><td><b>'+esc(v.vehicle_name)+'</b><div class="muted">'+esc(v.vehicle_number)+'</div></td><td>'+esc(v.vehicle_type)+'</td><td><span class="pill">'+esc(v.approval_status)+'</span></td></tr>').join('')+'</tbody></table></div></div></div>';
 shell('My Vehicles','Register your vehicles. They become available for dispatch only after BOWT approval.',body,'fleet');
 $('#vendorVehicleForm').onsubmit=async e=>{e.preventDefault();const form=e.currentTarget,fd=new FormData(form),b=Object.fromEntries(fd.entries()),files=[['rc','rc_file',null],['insurance','insurance_file',b.insurance_expiry],['permit','permit_file',b.permit_expiry]];delete b.rc_file;delete b.insurance_file;delete b.permit_file;b.vehicle_number=b.vehicle_number.trim().toUpperCase();b.vendor_id=vendorState.vendor.id;b.is_active=false;b.approval_status='pending';const btn=form.querySelector('button[type=submit],button:not([type])');if(btn){btn.disabled=true;btn.textContent='Saving vehicle...'}try{const saved=await request('/rest/v1/vehicles',{method:'POST',headers:{Prefer:'return=representation'},body:JSON.stringify(b)}),vehicle=saved[0];for(const [type,key,expiry] of files){const file=fd.get(key);if(!file?.size)throw Error('All three vehicle documents are required.');if(file.size>10*1024*1024)throw Error('Each vehicle document must be 10 MB or smaller.');if(!['image/jpeg','image/png','application/pdf'].includes(file.type))throw Error('Upload JPG, PNG or PDF vehicle documents.');const c=config(),ss=session(),safe=file.name.replace(/[^a-zA-Z0-9._-]/g,'_'),path=vendorState.user.id+'/vehicles/'+vehicle.id+'/'+type+'/'+crypto.randomUUID()+'-'+safe,up=await fetch(c.url.replace(/\/$/,'')+'/storage/v1/object/partner-documents/'+path.split('/').map(encodeURIComponent).join('/'),{method:'POST',headers:{apikey:c.key,Authorization:'Bearer '+ss.access_token,'Content-Type':file.type,'x-upsert':'false'},body:file});const raw=await up.text();let data;try{data=raw?JSON.parse(raw):null}catch{data=raw}if(!up.ok)throw Error(data?.message||data?.error||raw||'Vehicle document upload failed.');await request('/rest/v1/partner_documents',{method:'POST',headers:{Prefer:'return=minimal'},body:JSON.stringify({owner_user_id:vendorState.user.id,vendor_id:vendorState.vendor.id,vehicle_id:vehicle.id,document_type:type,file_path:path,expires_on:expiry||null,review_status:'pending'})})}showAlert('Vehicle and RC / Insurance / Permit documents submitted for approval.','success');await renderFleet()}catch(err){showAlert(err.message)}finally{if(btn){btn.disabled=false;btn.textContent='Submit vehicle with documents'}}};
}
async function renderDrivers(){
 await loadVendorData();
 const body='<div class="grid"><div class="panel"><h3>Register a driver</h3><form id="vendorDriverForm" class="stack"><label>Driver full name<input name="full_name" required></label><label>Mobile number<input name="mobile" inputmode="numeric" required placeholder="10 digit number"></label><label>Initial password<input name="password" type="password" minlength="8" required></label><label>Driving licence number<input name="driving_license_number"></label><label>Licence expiry<input name="driving_license_expiry" type="date"></label><button class="btn">Register driver for approval</button></form><p class="notice">Driver can log in using mobile number and password after BOWT Admin approval. No OTP login.</p></div><div class="panel"><h3>My drivers</h3><div class="tablewrap"><table class="data-table"><thead><tr><th>DRIVER</th><th>MOBILE</th><th>STATUS</th></tr></thead><tbody>'+vendorState.drivers.map(d=>'<tr><td>'+esc(d.full_name)+'</td><td>'+esc(d.mobile)+'</td><td><span class="pill">'+esc(d.registration_status)+'</span></td></tr>').join('')+'</tbody></table></div></div></div>';
 shell('My Drivers','Create driver logins for your vendor fleet. BOWT approval is mandatory before dispatch.',body,'drivers');
 $('#vendorDriverForm').onsubmit=async e=>{e.preventDefault();const b=Object.fromEntries(new FormData(e.currentTarget).entries());b.action='vendor_add_driver';try{const c=config(),s=session();const r=await fetch(c.url.replace(/\/$/,'')+'/functions/v1/partner-register',{method:'POST',headers:{apikey:c.key,Authorization:'Bearer '+s.access_token,'Content-Type':'application/json'},body:JSON.stringify(b)});const data=await r.json();if(!r.ok)throw Error(data.error||'Driver registration failed');showAlert('Driver registered and sent for BOWT approval.','success');await renderDrivers()}catch(err){showAlert(err.message)}};
}
async function renderStatements(){
 await loadVendorData();
 const [finances,accounts]=await Promise.all([
  window.requestAll('/rest/v1/booking_financials?select=booking_id,owner_agreed_income,customer_fare,customer_amount_collected,customer_amount_reported,vendor_settlement_direction,vendor_settlement_amount,commission_payable,collection_status&vendor_settlement_party_id=eq.'+vendorState.vendor.id+'&order=created_at.desc'),
  request('/rest/v1/ledger_accounts?select=id,display_name&party_type=eq.vendor&party_id=eq.'+vendorState.vendor.id)
 ]);
 const statementIds=[...new Set(finances.map(f=>f.booking_id).filter(Boolean))],bookingParts=[];
 for(let i=0;i<statementIds.length;i+=100)bookingParts.push(window.requestAll('/rest/v1/bookings?select=id,booking_code,pickup_city,drop_city,booking_source,vehicle_source&id=in.('+statementIds.slice(i,i+100).join(',')+')'));
 const statementBookings=(await Promise.all(bookingParts)).flat();
 const entries=accounts.length?await window.requestAll('/rest/v1/ledger_entries?select=debit,credit,status,entry_at,description,booking_id&account_id=eq.'+accounts[0].id+'&status=eq.posted&order=entry_at.desc'):[];
 const balance=entries.reduce((n,e)=>n+Number(e.debit||0)-Number(e.credit||0),0);
 const commissionPayable=finances.reduce((n,f)=>{const b=statementBookings.find(x=>x.id===f.booking_id)||{};return n+(b.booking_source==='vendor'&&b.vehicle_source==='own'?Number(f.commission_payable||0):0)},0);const payable=finances.filter(f=>f.vendor_settlement_direction==='payable_to_vendor').reduce((n,f)=>n+Number(f.vendor_settlement_amount||0),0)+commissionPayable;
 const receivable=finances.filter(f=>f.vendor_settlement_direction==='receivable_from_vendor').reduce((n,f)=>n+Number(f.vendor_settlement_amount||0),0);
 const body='<div class="stats"><div class="stat"><span>BOOKING TERMS</span><b>'+finances.length+'</b></div><div class="stat"><span>BOWT PAYABLE TO US</span><b>'+money(receivable)+'</b></div><div class="stat"><span>BOWT OWES VENDOR</span><b>'+money(payable)+'</b></div><div class="stat"><span>NET LEDGER POSITION</span><b>'+money(Math.abs(balance))+' '+(balance>0?'Due to BOWT':balance<0?'Due to vendor':'Settled')+'</b></div></div><div class="tablewrap"><table class="data-table"><thead><tr><th>BOOKING</th><th>TRIP</th><th>OWNER INCOME</th><th>SETTLEMENT DIRECTION</th><th>AMOUNT</th><th>COLLECTION</th></tr></thead><tbody>'+finances.map(f=>{const b=statementBookings.find(x=>x.id===f.booking_id)||{};const commission=b.booking_source==='vendor'&&b.vehicle_source==='own'?Number(f.commission_payable||0):0;const direction=commission>0?'payable_to_vendor · commission':f.vendor_settlement_direction;const amount=commission>0?commission:f.vendor_settlement_amount;return '<tr><td>'+esc(b.booking_code||f.booking_id)+'</td><td>'+esc((b.pickup_city||'')+' → '+(b.drop_city||''))+'</td><td>'+money(f.owner_agreed_income)+'</td><td>'+esc(direction)+'</td><td>'+money(amount)+'</td><td>'+esc(f.collection_status)+'<div class="muted">₹'+Number(f.customer_amount_collected||0).toLocaleString('en-IN')+' verified</div></td></tr>'}).join('')+'</tbody></table></div><p class="notice">Positive ledger balance means the vendor owes BOWT; negative means BOWT owes the vendor.</p><div class="panel"><h3>Posted ledger entries</h3><div class="tablewrap"><table class="data-table"><thead><tr><th>DATE</th><th>DESCRIPTION</th><th>DEBIT</th><th>CREDIT</th></tr></thead><tbody>'+entries.map(e=>'<tr><td>'+new Date(e.entry_at).toLocaleDateString('en-IN')+'</td><td>'+esc(e.description)+'</td><td>'+money(e.debit)+'</td><td>'+money(e.credit)+'</td></tr>').join('')+'</tbody></table></div></div>';
 shell('Vendor Statements','Booking terms and posted vendor ledger.',body,'statements');
}
async function renderProfile(){
 const body='<div class="grid"><div class="panel"><h3>Business profile</h3><div class="recentrow"><b>Business</b><span>'+esc(vendorState.vendor.business_name||vendorState.vendor.name)+'</span></div><div class="recentrow"><b>Contact</b><span>'+esc(vendorState.vendor.mobile)+'</span></div><div class="recentrow"><b>Verification</b><span class="pill">'+esc(vendorState.vendor.verification_status)+'</span></div><div class="recentrow"><b>Account</b><span class="pill">'+(vendorState.vendor.is_active?'Active':'Pending')+'</span></div></div><div class="panel"><h3>Partner rules</h3><p class="notice">Only approved drivers and vehicles can be assigned. Customer contact and trip details are limited to bookings assigned to your vendor account. Do not share customer data outside the trip.</p></div></div>';
 shell('Vendor Profile','Your account verification and service profile.',body,'profile');
}
async function renderTab(){
 try{
  if(vendorState.tab==='offers')await renderOffers();
  else if(vendorState.tab==='fleet')await renderFleet();
  else if(vendorState.tab==='drivers')await renderDrivers();
  else if(vendorState.tab==='statements')await renderStatements();
  else await renderProfile();
 }catch(e){$('#app').innerHTML='<div class="shell"><div class="panel"><h2>Vendor workspace could not load</h2><div class="alert error">'+esc(e.message)+'</div><button class="btn secondary" onclick="renderVendorPortal(window.__bowtVendorUser)">Retry</button></div></div>'}
}
window.renderVendorPortal=async function(user){
 vendorState.user=user;
 try{
  const rows=await request('/rest/v1/vendors?select=id,name,mobile,business_name,verification_status,is_active,email,address&user_id=eq.'+user.id+'&limit=1');
  if(!rows.length)throw Error('Vendor profile not found. Contact BOWT Admin.');
  vendorState.vendor=rows[0];
  if(!vendorState.vendor.is_active||vendorState.vendor.verification_status!=='approved'){
    $('#app').innerHTML='<div class="loginwrap"><div class="panel stack"><div class="brand"><div class="brandmark">B</div><div><h1>BOWT Vendor Verification</h1></div></div><div class="alert success">Your registration is '+esc(vendorState.vendor.verification_status)+'. BOWT Admin approval is required before using the vendor workspace.</div><button class="btn secondary" id="vendorPendingLogout">Logout</button></div></div>';
    $('#vendorPendingLogout').onclick=()=>{clearSession();renderLogin()};return;
  }
  window.__bowtVendorUser=user;
  vendorState.tab='offers';await renderTab();
  if(vendorState.timer)clearInterval(vendorState.timer);
  vendorState.timer=setInterval(()=>{loadNotifications()},12000);
 }catch(e){$('#app').innerHTML='<div class="loginwrap"><div class="panel"><h2>Vendor workspace unavailable</h2><div class="alert error">'+esc(e.message)+'</div><button class="btn secondary" onclick="clearSession();renderLogin()">Back to login</button></div></div>'}
};
})();
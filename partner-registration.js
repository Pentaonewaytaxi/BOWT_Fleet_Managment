(function(){
window.routeBOWTUser=async function(user){
 const role=user.app_metadata?.role;
 if(role==='admin'){await renderDashboard();window.startBOWTNotifications?.();return}
 const profiles=await request('/rest/v1/profiles?select=user_id,role,is_active,registration_status&user_id=eq.'+user.id+'&limit=1');
 const profile=profiles[0];
 if(!profile)throw Error('BOWT profile not found. Contact Admin.');
 if(!profile.is_active||profile.registration_status!=='approved'){
  clearSession();
  $('#app').innerHTML='<div class="loginwrap"><div class="panel stack"><div class="brand"><div class="brandmark">B</div><div><h1>BOWT Registration Review</h1></div></div><div class="alert success">Your '+esc(role)+' registration is '+esc(profile.registration_status||'pending')+'. BOWT Admin must approve your documents before you can use the application.</div><button class="btn secondary" id="pendingBack">Back to Login</button></div></div>';
  $('#pendingBack').onclick=()=>renderLogin();return;
 }
 if(role==='driver'){await renderDriverPortal(user);window.startBOWTNotifications?.();return}
 if(role==='vendor'){await renderVendorPortal(user);window.startBOWTNotifications?.();return}
 clearSession();throw Error('This account does not have an approved BOWT role.');
};
window.renderPartnerRegistration=function(){
 $('#app').innerHTML='<div class="loginwrap"><div class="panel stack"><div class="brand"><div class="brandmark">B</div><div><h1>Join BOWT Network</h1><div class="muted">One application for drivers and vendors</div></div></div><p class="notice">Register with mobile number and password. No OTP login. Your account remains pending until BOWT Admin verifies the required documents.</p><form id="partnerRegisterForm" class="stack"><label>Register as<select name="role" id="partnerRole"><option value="driver">Driver</option><option value="vendor">Vendor / Fleet Partner</option></select></label><label>Full name<input name="full_name" required placeholder="Your full name"></label><label>Mobile number<input name="mobile" required inputmode="numeric" placeholder="10 digit Indian mobile"></label><div id="partnerBusinessFields" class="hidden"><label>Business name<input name="business_name" placeholder="Business / travel company"></label><label>Email (optional)<input name="email" type="email"></label><label>Business address<input name="address"></label></div><div id="partnerDriverFields"><label>Driving licence number<input name="driving_license_number"></label><label>Driving licence expiry<input name="driving_license_expiry" type="date"></label></div><label>Password<input name="password" type="password" minlength="8" autocomplete="new-password" required></label><label>Confirm password<input name="confirm_password" type="password" minlength="8" required></label><div id="alert" class="alert hidden"></div><button class="btn" id="partnerRegisterSubmit">Submit registration</button></form><button class="btn secondary" id="partnerLoginBack">Already registered? Login</button></div></div>';
 const form=$('#partnerRegisterForm'),role=$('#partnerRole');
 const sync=()=>{$('#partnerBusinessFields').classList.toggle('hidden',role.value!=='vendor');$('#partnerDriverFields').classList.toggle('hidden',role.value!=='driver')};
 role.onchange=sync;sync();$('#partnerLoginBack').onclick=()=>renderLogin();
 form.onsubmit=async e=>{
  e.preventDefault();const b=Object.fromEntries(new FormData(form).entries());if(b.password!==b.confirm_password){showAlert('Passwords do not match.');return}
  delete b.confirm_password;const btn=$('#partnerRegisterSubmit');btn.disabled=true;btn.textContent='Submitting...';
  try{const c=config(),res=await fetch(c.url.replace(/\/$/,'')+'/functions/v1/partner-register',{method:'POST',headers:{apikey:c.key,'Content-Type':'application/json'},body:JSON.stringify(b)});const data=await res.json();if(!res.ok)throw Error(data.error||'Registration failed');
   $('#app').innerHTML='<div class="loginwrap"><div class="panel stack"><div class="brand"><div class="brandmark">B</div><div><h1>Registration submitted</h1></div></div><div class="alert success">Your '+esc(data.role)+' registration has been submitted. BOWT Admin will review your profile and documents. You can log in using your mobile number and password after approval.</div><button class="btn" id="registrationLogin">Return to Login</button></div></div>';
   $('#registrationLogin').onclick=()=>renderLogin();
  }catch(err){showAlert(err.message)}finally{btn.disabled=false;btn.textContent='Submit registration'}
 };
};
})();
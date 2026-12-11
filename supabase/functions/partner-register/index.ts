import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
function phoneOf(v:unknown){const d=String(v??"").replace(/\D/g,"");if(d.length===10)return "+91"+d;if(d.length===12&&d.startsWith("91"))return "+"+d;throw new Error("Valid 10 digit Indian mobile number is required.");}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try{
  const url=Deno.env.get("SUPABASE_URL");
  const publishableKeys=JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS")??"{}");
  const publishable=publishableKeys.default??Deno.env.get("SUPABASE_ANON_KEY");
  const secretKeys=JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS")??"{}");
  const secret=secretKeys.default??Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!publishable||!secret)return reply({error:"Supabase Edge Function secrets are not configured."},500);
  const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
  const body=await req.json(),action=String(body.action??"self_register");
  let role=String(body.role??""),vendorId:string|null=null;
  if(action==="admin_update_party_roles"){
   const token=(req.headers.get("Authorization")??"").replace(/^Bearer\\s+/i,"");
   if(!token)return reply({error:"Admin login required."},401);
   const userClient=createClient(url,publishable,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:"Bearer "+token}}});
   const {data:authData,error:authError}=await userClient.auth.getUser(token);
   if(authError||!authData.user||authData.user.app_metadata?.role!=="admin")return reply({error:"Admin access required."},403);
   const partyId=String(body.party_id??"");
   const roles=[...new Set((Array.isArray(body.party_roles)?body.party_roles:[]).map((x:unknown)=>String(x)).filter((x:string)=>["vendor","supplier"].includes(x)))];
   if(!partyId||roles.length<1)return reply({error:"Choose Vendor, Supplier or both roles."},400);
   const {data:party,error:partyError}=await admin.from("vendors").select("id,user_id,party_roles").eq("id",partyId).maybeSingle();
   if(partyError||!party)return reply({error:partyError?.message??"Party not found."},404);
   const {error:updateError}=await admin.from("vendors").update({party_roles:roles}).eq("id",partyId);
   if(updateError)return reply({error:updateError.message},400);
   if(party.user_id){
    const selectedRole=roles.length===1?roles[0]:(["vendor","supplier"].includes(String((await admin.auth.admin.getUserById(party.user_id)).data.user?.app_metadata?.role))?String((await admin.auth.admin.getUserById(party.user_id)).data.user?.app_metadata?.role):"vendor");
    const {data:userData,error:userError}=await admin.auth.admin.getUserById(party.user_id);
    if(userError||!userData.user)return reply({error:userError?.message??"Linked user not found."},400);
    const {error:authUpdateError}=await admin.auth.admin.updateUserById(party.user_id,{app_metadata:{...userData.user.app_metadata,role:selectedRole}});
    if(authUpdateError)return reply({error:authUpdateError.message},400);
    const {error:profileUpdateError}=await admin.from("profiles").update({role:selectedRole}).eq("user_id",party.user_id);
    if(profileUpdateError)return reply({error:profileUpdateError.message},400);
   }
   return reply({success:true,party_id:partyId,party_roles:roles});
  }
  if(action==="vendor_add_driver"){
   const token=(req.headers.get("Authorization")??"").replace(/^Bearer\s+/i,"");
   if(!token)return reply({error:"Vendor login required."},401);
   const userClient=createClient(url,publishable,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:"Bearer "+token}}});
   const {data:authData,error:authError}=await userClient.auth.getUser(token);
   if(authError||!authData.user||authData.user.app_metadata?.role!=="vendor")return reply({error:"Only a vendor can register drivers."},403);
   const {data:vendor}=await admin.from("vendors").select("id,is_active,verification_status").eq("user_id",authData.user.id).maybeSingle();
   if(!vendor||!vendor.is_active||vendor.verification_status!=="approved")return reply({error:"Vendor approval is required before adding drivers."},403);
   vendorId=vendor.id;role="driver";
  }else if(action!=="self_register"||!["driver","vendor","supplier"].includes(role)){return reply({error:"Choose Driver, Vendor or Supplier registration."},400);}
  const fullName=String(body.full_name??"").trim(),mobile=phoneOf(body.mobile),password=String(body.password??"");
  if(!fullName||password.length<8)return reply({error:"Name and a password of at least 8 characters are required."},400);
  const {data:duplicate}=await admin.from("profiles").select("user_id").eq("mobile",mobile).maybeSingle();
  if(duplicate)return reply({error:"This mobile number is already registered."},409);
  const {data:created,error:createError}=await admin.auth.admin.createUser({phone:mobile,phone_confirm:true,password,app_metadata:{role},user_metadata:{full_name:fullName,registration_source:action}});
  if(createError||!created.user)return reply({error:createError?.message??"Could not create account."},400);
  let createdVendorId=vendorId;
  let existingVendorBefore:Record<string,unknown>|null=null;
  if(role==="vendor"||role==="supplier"){
   const {data:existingVendor,error:existingVendorError}=await admin.from("vendors").select("id,user_id,name,business_name,mobile,email,address,is_active,verification_status,notes,party_roles").eq("mobile",mobile).maybeSingle();
   if(existingVendorError){await admin.auth.admin.deleteUser(created.user.id);return reply({error:existingVendorError.message},400);}
   if(existingVendor?.user_id){await admin.auth.admin.deleteUser(created.user.id);return reply({error:"This vendor mobile number is already linked to a BOWT account."},409);}
   const roles=[...new Set([...(existingVendor?.party_roles??[]),role])];
   const vendorValues={user_id:created.user.id,name:fullName,business_name:String(body.business_name??fullName).trim(),mobile,email:body.email?String(body.email).trim():null,address:body.address?String(body.address).trim():null,is_active:false,verification_status:"pending",party_roles:roles};
   if(existingVendor){
    existingVendorBefore=existingVendor;
    const {data:v,error:ve}=await admin.from("vendors").update(vendorValues).eq("id",existingVendor.id).select("id").single();
    if(ve||!v){await admin.auth.admin.deleteUser(created.user.id);return reply({error:"Existing vendor profile could not be linked: "+(ve?.message??"unknown error")},400);}
    createdVendorId=v.id;
   }else{
    const {data:v,error:ve}=await admin.from("vendors").insert(vendorValues).select("id").single();
    if(ve||!v){await admin.auth.admin.deleteUser(created.user.id);return reply({error:"Vendor profile could not be saved: "+(ve?.message??"unknown error")},400);}
    createdVendorId=v.id;
   }
  }
  const {error:profileError}=await admin.from("profiles").insert({user_id:created.user.id,full_name:fullName,mobile,role,vendor_id:createdVendorId,is_active:false,registration_status:"pending",address:body.address??null,driving_license_number:body.driving_license_number??null,driving_license_expiry:body.driving_license_expiry||null,pay_basis:body.pay_basis==="fixed_salary"?"fixed_salary":"booking",monthly_salary:Number(body.monthly_salary??0),daily_allowance:Number(body.daily_allowance??300)});
  if(profileError){if((role==="vendor"||role==="supplier")&&createdVendorId){if(existingVendorBefore)await admin.from("vendors").update(existingVendorBefore).eq("id",createdVendorId);else {await admin.from("ledger_accounts").delete().eq("party_id",createdVendorId);await admin.from("vendors").delete().eq("id",createdVendorId)}}await admin.auth.admin.deleteUser(created.user.id);return reply({error:"Profile could not be saved: "+profileError.message},400);}
  return reply({success:true,role,registration_status:"pending",message:"Registration submitted. BOWT Admin approval is required before login."},201);
 }catch(e){return reply({error:e instanceof Error?e.message:"Unexpected error."},400);}
});
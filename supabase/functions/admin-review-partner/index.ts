import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try{
  const url=Deno.env.get("SUPABASE_URL"),publishable=Deno.env.get("SUPABASE_ANON_KEY"),secret=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!url||!publishable||!secret)return reply({error:"Supabase Edge Function secrets are not configured."},500);
  const token=(req.headers.get("Authorization")??"").replace(/^Bearer\s+/i,"");if(!token)return reply({error:"Admin login required."},401);
  const caller=createClient(url,publishable,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:"Bearer "+token}}});
  const {data:authData,error:authError}=await caller.auth.getUser(token);
  if(authError||!authData.user||authData.user.app_metadata?.role!=="admin")return reply({error:"Only Admin can review registrations."},403);
  const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}}),body=await req.json();
  const userId=String(body.user_id??""),decision=String(body.decision??"");
  if(!userId||!["approve","reject","suspend"].includes(decision))return reply({error:"Valid user_id and decision are required."},400);
  const {data:profile,error:readError}=await admin.from("profiles").select("user_id,role,vendor_id,registration_status").eq("user_id",userId).single();
  if(readError||!profile||!["driver","vendor"].includes(profile.role))return reply({error:"Pending partner profile not found."},404);
  const status=decision==="approve"?"approved":decision==="reject"?"rejected":"suspended",active=decision==="approve";
  const {error:updateError}=await admin.from("profiles").update({registration_status:status,is_active:active}).eq("user_id",userId);
  if(updateError)return reply({error:updateError.message},400);
  if(profile.role==="vendor"&&profile.vendor_id){const {error:e}=await admin.from("vendors").update({verification_status:status,is_active:active}).eq("id",profile.vendor_id);if(e)return reply({error:e.message},400);}
  const {error:metaError}=await admin.auth.admin.updateUserById(userId,{app_metadata:{role:profile.role}});
  if(metaError)return reply({error:metaError.message},400);
  await admin.from("user_notifications").insert({recipient_user_id:userId,notification_type:"registration_review",title:active?"BOWT account approved":"BOWT registration update",body:active?"Your BOWT account is approved. You can now sign in.":"Your registration status is "+status+". Contact BOWT Admin for details."});
  await admin.from("audit_log").insert({actor_id:authData.user.id,table_name:"profiles",record_id:userId,action:"partner_"+decision,old_data:{registration_status:profile.registration_status},new_data:{registration_status:status,is_active:active}});
  return reply({success:true,user_id:userId,role:profile.role,registration_status:status});
 }catch(e){return reply({error:e instanceof Error?e.message:"Unexpected error."},400);}
});
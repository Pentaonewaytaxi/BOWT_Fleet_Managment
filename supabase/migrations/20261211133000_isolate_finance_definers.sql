-- Move SECURITY DEFINER implementations into the non-API private schema.
-- Public PostgREST endpoints are thin SECURITY INVOKER wrappers; the private functions
-- retain the authorization checks and execute with the database owner privileges.
grant usage on schema private to authenticated;

alter function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) set schema private;
alter function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) set schema private;
alter function public.create_booking_v2(jsonb) set schema private;
alter function public.partner_create_booking(jsonb) set schema private;
alter function public.partner_submit_payment(numeric,text,text,uuid) set schema private;
alter function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) set schema private;

revoke all on function private.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) from public,anon;
grant execute on function private.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) to authenticated;
revoke all on function private.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) from public,anon;
grant execute on function private.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) to authenticated;
revoke all on function private.create_booking_v2(jsonb) from public,anon;
grant execute on function private.create_booking_v2(jsonb) to authenticated;
revoke all on function private.partner_create_booking(jsonb) from public,anon;
grant execute on function private.partner_create_booking(jsonb) to authenticated;
revoke all on function private.partner_submit_payment(numeric,text,text,uuid) from public,anon;
grant execute on function private.partner_submit_payment(numeric,text,text,uuid) to authenticated;
revoke all on function private.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) from public,anon;
grant execute on function private.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) to authenticated;

create function public.admin_complete_partner_booking(
 p_booking_id uuid,p_customer_fare numeric,p_vendor_amount numeric,p_supplier_amount numeric,
 p_collection_holder text,p_payment_mode text,p_supplier_party_id uuid,p_customer_cash_to_collect numeric
) returns jsonb language sql security invoker set search_path=''
as $$ select private.admin_complete_partner_booking($1,$2,$3,$4,$5,$6,$7,$8); $$;

create function public.admin_save_round_trip_pricing(
 p_vehicle_type text,p_minimum_km_per_day numeric,p_rate_per_km numeric,p_driver_food_per_day numeric,
 p_night_allowance numeric,p_toll_extra boolean,p_parking_extra boolean,p_permit_extra boolean,p_effective_from date
) returns uuid language sql security invoker set search_path=''
as $$ select private.admin_save_round_trip_pricing($1,$2,$3,$4,$5,$6,$7,$8,$9); $$;

create function public.create_booking_v2(p_payload jsonb)
returns jsonb language sql security invoker set search_path=''
as $$ select private.create_booking_v2($1); $$;

create function public.partner_create_booking(p_payload jsonb)
returns jsonb language sql security invoker set search_path=''
as $$ select private.partner_create_booking($1); $$;

create function public.partner_submit_payment(p_amount numeric,p_mode text,p_reference text,p_booking_id uuid)
returns uuid language sql security invoker set search_path=''
as $$ select private.partner_submit_payment($1,$2,$3,$4); $$;

create function public.record_party_adjustment(
 p_party_id uuid,p_adjustment_type text,p_amount numeric,p_direction text,p_description text,
 p_booking_id uuid,p_reference text,p_entry_date date
) returns uuid language sql security invoker set search_path=''
as $$ select private.record_party_adjustment($1,$2,$3,$4,$5,$6,$7,$8); $$;

revoke all on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) from public,anon;
revoke all on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) from public,anon;
revoke all on function public.create_booking_v2(jsonb) from public,anon;
revoke all on function public.partner_create_booking(jsonb) from public,anon;
revoke all on function public.partner_submit_payment(numeric,text,text,uuid) from public,anon;
revoke all on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) from public,anon;
grant execute on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) to authenticated;
grant execute on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) to authenticated;
grant execute on function public.create_booking_v2(jsonb) to authenticated;
grant execute on function public.partner_create_booking(jsonb) to authenticated;
grant execute on function public.partner_submit_payment(numeric,text,text,uuid) to authenticated;
grant execute on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) to authenticated;

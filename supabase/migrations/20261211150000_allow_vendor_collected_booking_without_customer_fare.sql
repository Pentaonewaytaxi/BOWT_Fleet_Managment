do $migration$
declare
  v_source text;
  v_old text := 'if p_payload->>''booking_source''=''vendor'' and p_payload->>''vehicle_source''=''own'' and (v_customer_fare<=0 or v_vendor_amount<=0) then';
  v_new text := 'if p_payload->>''booking_source''=''vendor'' and p_payload->>''vehicle_source''=''own'' and (v_vendor_amount<=0 or (v_holder<>''vendor'' and v_customer_fare<=0)) then';
begin
  select p.prosrc into v_source
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='private' and p.proname='create_booking_v2'
    and pg_get_function_identity_arguments(p.oid)='p_payload jsonb';
  if v_source is null then raise exception 'private.create_booking_v2(jsonb) was not found'; end if;
  if position(v_old in v_source)=0 then raise exception 'Expected Vendor + Own validation clause was not found'; end if;
  v_source := replace(v_source,v_old,v_new);
  execute format('create or replace function private.create_booking_v2(p_payload jsonb) returns jsonb language plpgsql security definer set search_path to '''' as %L',v_source);
end
$migration$;

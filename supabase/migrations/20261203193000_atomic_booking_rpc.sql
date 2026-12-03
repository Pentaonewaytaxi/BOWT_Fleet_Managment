create or replace function public.create_booking(p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_customer_id uuid; v_vendor_id uuid; v_booking_id uuid; v_booking_code text;
  v_stop jsonb; v_stop_order integer := 0;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  insert into public.customers(name,mobile)
  values(trim(p_payload->'customer'->>'name'),trim(p_payload->'customer'->>'mobile'))
  on conflict(mobile) do update set name=excluded.name returning id into v_customer_id;
  if p_payload->>'booking_source'='vendor' then
    insert into public.vendors(name,mobile)
    values(trim(p_payload->'vendor'->>'name'),trim(p_payload->'vendor'->>'mobile'))
    on conflict(mobile) do update set name=excluded.name returning id into v_vendor_id;
  end if;
  insert into public.bookings(created_by,booking_source,vehicle_source,service_type,pickup_at,
    pickup_location,pickup_map_url,pickup_city,customer_id,customer_name,customer_mobile,
    drop_location,drop_city,visit_locations,rental_hours,rental_km_limit,vehicle_id,market_vehicle_details,
    vendor_id,vendor_name_snapshot,vendor_mobile_snapshot,payment_mode,customer_cash_to_collect,
    commission_payable,booking_cost_to_us,vendor_receivable,supplier_payable,estimated_income,
    collection_holder,notes,assigned_driver_id)
  values((select auth.uid()),p_payload->>'booking_source',p_payload->>'vehicle_source',p_payload->>'service_type',
    (p_payload->>'pickup_at')::timestamptz,nullif(trim(p_payload->>'pickup_location'),''),nullif(trim(p_payload->>'pickup_map_url'),''),
    nullif(trim(p_payload->>'pickup_city'),''),v_customer_id,trim(p_payload->'customer'->>'name'),trim(p_payload->'customer'->>'mobile'),
    nullif(trim(p_payload->>'drop_location'),''),nullif(trim(p_payload->>'drop_city'),''),coalesce(p_payload->'visit_locations','[]'::jsonb),
    nullif(p_payload->>'rental_hours','')::numeric,nullif(p_payload->>'rental_km_limit','')::numeric,
    nullif(p_payload->>'vehicle_id','')::uuid,nullif(trim(p_payload->>'market_vehicle_details'),''),
    v_vendor_id,case when v_vendor_id is null then 'Own' else trim(p_payload->'vendor'->>'name') end,
    case when v_vendor_id is null then null else trim(p_payload->'vendor'->>'mobile') end,
    p_payload->>'payment_mode',coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),
    coalesce(nullif(p_payload->>'commission_payable','')::numeric,0),coalesce(nullif(p_payload->>'booking_cost_to_us','')::numeric,0),
    coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0),coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),
    coalesce(nullif(p_payload->>'estimated_income','')::numeric,0),coalesce(nullif(p_payload->>'collection_holder',''),'driver'),
    nullif(trim(p_payload->>'notes'),''),nullif(p_payload->>'assigned_driver_id','')::uuid)
  returning id,booking_code into v_booking_id,v_booking_code;
  for v_stop in select value from jsonb_array_elements(coalesce(p_payload->'visit_locations','[]'::jsonb)) loop
    v_stop_order:=v_stop_order+1;
    if jsonb_typeof(v_stop)='object' then
      insert into public.booking_stops(booking_id,stop_order,location,city,notes)
      values(v_booking_id,v_stop_order,trim(v_stop->>'location'),nullif(trim(v_stop->>'city'),''),nullif(trim(v_stop->>'notes'),''));
    else
      insert into public.booking_stops(booking_id,stop_order,location)
      values(v_booking_id,v_stop_order,trim(v_stop#>>'{}'));
    end if;
  end loop;
  return jsonb_build_object('id',v_booking_id,'booking_code',v_booking_code);
end;
$$;
revoke all on function public.create_booking(jsonb) from public,anon;
grant execute on function public.create_booking(jsonb) to authenticated;

create or replace function public.create_booking(p_payload jsonb)
returns jsonb
language plpgsql
set search_path to ''
as $function$
declare
  v_customer_id uuid;
  v_vendor_id uuid;
  v_assigned_vendor_id uuid;
  v_booking_id uuid;
  v_booking_code text;
  v_stop jsonb;
  v_stop_order integer := 0;
  v_driver_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required';
  end if;
  if (select auth.jwt()->'app_metadata'->>'role') <> 'admin' then
    raise exception 'Only Admin can create office bookings.';
  end if;

  insert into public.customers(name,mobile)
  values(trim(p_payload->'customer'->>'name'),trim(p_payload->'customer'->>'mobile'))
  on conflict(mobile) do update set name=excluded.name
  returning id into v_customer_id;

  if p_payload->>'booking_source'='vendor' then
    insert into public.vendors(name,mobile)
    values(trim(p_payload->'vendor'->>'name'),trim(p_payload->'vendor'->>'mobile'))
    on conflict(mobile) do update set name=excluded.name
    returning id into v_vendor_id;
  end if;

  if nullif(p_payload->>'assigned_vendor_id','') is not null then
    select v.id into v_assigned_vendor_id
    from public.vendors v
    where v.id=(p_payload->>'assigned_vendor_id')::uuid
      and v.is_active=true and v.verification_status='approved' and v.user_id is not null;
    if v_assigned_vendor_id is null then
      raise exception 'Choose an approved BOWT vendor account for market vehicle assignment.';
    end if;
  elsif p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then
    select v.id into v_assigned_vendor_id
    from public.vendors v
    where v.id=v_vendor_id and v.is_active=true and v.verification_status='approved' and v.user_id is not null;
  end if;

  v_driver_id:=nullif(p_payload->>'assigned_driver_id','')::uuid;
  if v_driver_id is not null and not exists(
    select 1 from public.profiles p
    where p.user_id=v_driver_id and p.role='driver' and p.is_active=true and p.registration_status='approved'
  ) then
    raise exception 'Choose an approved active driver.';
  end if;

  insert into public.bookings(
    created_by,booking_source,vehicle_source,service_type,pickup_at,
    pickup_location,pickup_map_url,pickup_city,
    customer_id,customer_name,customer_mobile,
    drop_location,drop_city,visit_locations,rental_hours,rental_km_limit,
    vehicle_id,market_vehicle_details,vendor_id,vendor_name_snapshot,vendor_mobile_snapshot,
    assigned_vendor_id,
    payment_mode,customer_cash_to_collect,commission_payable,booking_cost_to_us,
    vendor_receivable,supplier_payable,estimated_income,collection_holder,
    notes,assigned_driver_id
  ) values(
    (select auth.uid()),
    p_payload->>'booking_source',
    p_payload->>'vehicle_source',
    p_payload->>'service_type',
    (p_payload->>'pickup_at')::timestamptz,
    nullif(trim(p_payload->>'pickup_location'),''),
    nullif(trim(p_payload->>'pickup_map_url'),''),
    nullif(trim(p_payload->>'pickup_city'),''),
    v_customer_id,
    trim(p_payload->'customer'->>'name'),
    trim(p_payload->'customer'->>'mobile'),
    nullif(trim(p_payload->>'drop_location'),''),
    nullif(trim(p_payload->>'drop_city'),''),
    coalesce(p_payload->'visit_locations','[]'::jsonb),
    nullif(p_payload->>'rental_hours','')::numeric,
    nullif(p_payload->>'rental_km_limit','')::numeric,
    nullif(p_payload->>'vehicle_id','')::uuid,
    nullif(trim(p_payload->>'market_vehicle_details'),''),
    v_vendor_id,
    case when v_vendor_id is null then 'Own' else trim(p_payload->'vendor'->>'name') end,
    case when v_vendor_id is null then null else trim(p_payload->'vendor'->>'mobile') end,
    v_assigned_vendor_id,
    p_payload->>'payment_mode',
    coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),
    coalesce(nullif(p_payload->>'commission_payable','')::numeric,0),
    coalesce(nullif(p_payload->>'booking_cost_to_us','')::numeric,0),
    coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0),
    coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),
    coalesce(nullif(p_payload->>'estimated_income','')::numeric,0),
    coalesce(nullif(p_payload->>'collection_holder',''),'driver'),
    nullif(trim(p_payload->>'notes'),''),
    v_driver_id
  )
  returning id,booking_code into v_booking_id,v_booking_code;

  for v_stop in select value from jsonb_array_elements(coalesce(p_payload->'visit_locations','[]'::jsonb))
  loop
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
$function$;

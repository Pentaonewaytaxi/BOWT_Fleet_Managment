-- Partner self-service booking requests. Financial terms remain unposted until Admin records
-- the commercial settlement, so partner-submitted booking data cannot create unverified balances.
create or replace function public.partner_create_booking(p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid:=auth.uid(); v_role text:=coalesce(auth.jwt()->'app_metadata'->>'role','');
  v_party public.vendors%rowtype; v_customer_id uuid; v_booking_id uuid; v_booking_code text;
  v_vehicle_source text; v_service text; v_driver uuid; v_stop jsonb; v_order integer:=0; v_booking_source text; v_trip_days numeric; v_trip_km numeric; v_nights integer:=0; v_round_trip_type text; v_round_trip_estimate numeric:=0;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if v_role not in ('vendor','supplier') then raise exception 'Vendor or Supplier login required.'; end if;
  select * into v_party from public.vendors where user_id=v_uid and is_active and verification_status='approved';
  if not found then raise exception 'Approved Vendor / Supplier account not found.'; end if;
  if not (v_role=any(v_party.party_roles)) then raise exception 'Your party role is not enabled.'; end if;
  v_vehicle_source:=coalesce(nullif(p_payload->>'vehicle_source',''),case when v_role='supplier' then 'market' else 'own' end);
  if v_vehicle_source not in ('own','market') then raise exception 'Invalid vehicle source.'; end if;
  if v_vehicle_source='own' and not ('vendor'=any(v_party.party_roles)) then raise exception 'Own fleet booking requires Vendor role.'; end if;
  if v_vehicle_source='market' and not ('supplier'=any(v_party.party_roles)) then raise exception 'Market vehicle booking requires Supplier role.'; end if;
  v_booking_source:=case when v_role='vendor' then 'vendor' else 'own' end;
  v_service:=coalesce(p_payload->>'service_type','one_way_drop');
  if v_service not in ('local_pickup_drop','local_rental','one_way_drop','return_trip') then raise exception 'Invalid service type.'; end if;
  if v_service='return_trip' then
    v_trip_days:=nullif(p_payload->>'trip_days','')::numeric;
    v_trip_km:=nullif(p_payload->>'estimated_trip_km','')::numeric;
    v_nights:=coalesce(nullif(p_payload->>'night_count','')::integer,0);
    v_round_trip_type:=coalesce(nullif(btrim(p_payload->>'round_trip_vehicle_type'),''),'Sedan');
    v_round_trip_estimate:=private.calculate_round_trip_estimate(v_round_trip_type,v_trip_days,v_trip_km,v_nights,
      (p_payload->>'pickup_at')::timestamptz::date);
  end if;
  if v_service in ('local_pickup_drop','one_way_drop') and coalesce(nullif(btrim(p_payload->>'drop_location'),''),nullif(btrim(p_payload->>'drop_city'),'')) is null then raise exception 'Drop City / Location is required.'; end if;
  if nullif(btrim(p_payload->>'customer_name'),'') is null or nullif(btrim(p_payload->>'customer_mobile'),'') is null then
    raise exception 'Customer name and mobile are required.';
  end if;
  if nullif(p_payload->>'pickup_at','') is null or (p_payload->>'pickup_at')::timestamptz<now() then
    raise exception 'Pickup date/time must be current or future.';
  end if;
  if v_vehicle_source='own' then
    if nullif(p_payload->>'vehicle_id','') is null or not exists(
      select 1 from public.vehicles where id=(p_payload->>'vehicle_id')::uuid
      and vendor_id=v_party.id and is_active and approval_status='approved'
    ) then raise exception 'Select one of your approved vehicles.'; end if;
  elsif nullif(btrim(p_payload->>'market_vehicle_details'),'') is null then
    raise exception 'Market vehicle details are required.';
  end if;
  v_driver:=nullif(p_payload->>'assigned_driver_id','')::uuid;
  if v_driver is not null and not exists(select 1 from public.profiles where user_id=v_driver and vendor_id=v_party.id and role='driver' and is_active and registration_status='approved') then
    raise exception 'Driver must be approved and linked to your party.';
  end if;
  insert into public.customers(name,mobile)
  values(btrim(p_payload->>'customer_name'),btrim(p_payload->>'customer_mobile'))
  on conflict(mobile) do update set name=excluded.name returning id into v_customer_id;
  insert into public.bookings(created_by,booking_source,vehicle_source,service_type,pickup_at,pickup_location,pickup_city,
    customer_id,customer_name,customer_mobile,drop_location,drop_city,visit_locations,rental_hours,rental_km_limit,
    vehicle_id,market_vehicle_details,vendor_id,vendor_name_snapshot,vendor_mobile_snapshot,assigned_vendor_id,
    trip_days,estimated_trip_km,night_count,round_trip_vehicle_type,round_trip_estimate,payment_mode,collection_holder,status,assigned_driver_id,vendor_acceptance_status,notes)
  values(v_uid,v_booking_source,v_vehicle_source,v_service,(p_payload->>'pickup_at')::timestamptz,
    nullif(btrim(p_payload->>'pickup_location'),''),nullif(btrim(p_payload->>'pickup_city'),''),
    v_customer_id,btrim(p_payload->>'customer_name'),btrim(p_payload->>'customer_mobile'),
    coalesce(nullif(btrim(p_payload->>'drop_location'),''),nullif(btrim(p_payload->>'drop_city'),'')),nullif(btrim(p_payload->>'drop_city'),''),
    coalesce(p_payload->'visit_locations','[]'::jsonb),nullif(p_payload->>'rental_hours','')::numeric,
    nullif(p_payload->>'rental_km_limit','')::numeric,
    case when v_vehicle_source='own' then (p_payload->>'vehicle_id')::uuid else null end,
    nullif(btrim(p_payload->>'market_vehicle_details'),''),
    case when v_booking_source='vendor' then v_party.id else null end,v_party.name,v_party.mobile,
    case when v_vehicle_source='market' then v_party.id else null end,
    v_trip_days,v_trip_km,v_nights,v_round_trip_type,v_round_trip_estimate,
    coalesce(nullif(p_payload->>'payment_mode',''),'cash'),'none','booked',v_driver,'accepted',
    nullif(btrim(p_payload->>'notes'),''))
  returning id,booking_code into v_booking_id,v_booking_code;
  insert into public.booking_financials(
    booking_id,customer_id,owner_agreed_income,customer_fare,customer_amount_reported,
    customer_amount_collected,customer_collection_mode,collection_holder,
    vendor_settlement_direction,vendor_settlement_amount,driver_collection_required,
    collection_status,payment_instruction,financial_review_status
  ) values(
    v_booking_id,v_customer_id,0,0,0,0,coalesce(nullif(p_payload->>'payment_mode',''),'cash'),
    'none','none',0,false,'pending','Awaiting Admin commercial terms and settlement instructions.','pending'
  );
  for v_stop in select value from jsonb_array_elements(coalesce(p_payload->'visit_locations','[]'::jsonb))
  loop
    v_order:=v_order+1;
    if jsonb_typeof(v_stop)='object' then
      insert into public.booking_stops(booking_id,stop_order,location,city)
      values(v_booking_id,v_order,btrim(v_stop->>'location'),nullif(btrim(v_stop->>'city'),''));
    end if;
  end loop;
  return jsonb_build_object('id',v_booking_id,'booking_code',v_booking_code,'round_trip_estimate',v_round_trip_estimate,'financial_review_status','awaiting_admin_terms');
end;
$$;
revoke all on function public.partner_create_booking(jsonb) from public;
grant execute on function public.partner_create_booking(jsonb) to authenticated;

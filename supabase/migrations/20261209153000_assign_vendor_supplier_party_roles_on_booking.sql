CREATE OR REPLACE FUNCTION public.create_booking(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_customer_id uuid;
  v_vendor_id uuid;
  v_assigned_vendor_id uuid;
  v_booking_id uuid;
  v_booking_code text;
  v_stop jsonb;
  v_stop_order integer := 0;
  v_driver_id uuid;
  v_holder text;
  v_customer_fare numeric;
  v_customer_collected numeric;
  v_owner_income numeric;
  v_vendor_amount numeric;
  v_vendor_direction text;
  v_instruction text;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if (select auth.jwt()->'app_metadata'->>'role') <> 'admin' then raise exception 'Only Admin can create office bookings.'; end if;

  insert into public.customers(name,mobile)
  values(trim(p_payload->'customer'->>'name'),trim(p_payload->'customer'->>'mobile'))
  on conflict(mobile) do update set name=excluded.name
  returning id into v_customer_id;

  if p_payload->>'booking_source'='vendor'
     or (p_payload->>'vehicle_source'='market'
         and nullif(trim(p_payload->'vendor'->>'name'),'') is not null
         and nullif(trim(p_payload->'vendor'->>'mobile'),'') is not null) then
    insert into public.vendors(name,mobile,party_roles)
    values(
      trim(p_payload->'vendor'->>'name'),
      trim(p_payload->'vendor'->>'mobile'),
      case
        when p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then array['vendor','supplier']::text[]
        when p_payload->>'booking_source'='vendor' then array['vendor']::text[]
        else array['supplier']::text[]
      end
    )
    on conflict(mobile) do update
      set name=excluded.name,
          party_roles=(select array_agg(distinct role order by role)
                       from unnest(public.vendors.party_roles||excluded.party_roles) role)
    returning id into v_vendor_id;
  end if;

  if nullif(p_payload->>'assigned_vendor_id','') is not null then
    select v.id into v_assigned_vendor_id
    from public.vendors v
    where v.id=(p_payload->>'assigned_vendor_id')::uuid
      and v.is_active=true and v.verification_status='approved' and v.user_id is not null;
    if v_assigned_vendor_id is null then raise exception 'Choose an approved BOWT vendor account for market vehicle assignment.'; end if;
  elsif p_payload->>'vehicle_source'='market' then
    select v.id into v_assigned_vendor_id
    from public.vendors v
    where v.id=v_vendor_id and v.is_active=true and v.verification_status='approved' and v.user_id is not null;
  end if;

  v_driver_id:=nullif(p_payload->>'assigned_driver_id','')::uuid;
  if v_driver_id is not null and not exists(
    select 1 from public.profiles p where p.user_id=v_driver_id and p.role='driver' and p.is_active=true and p.registration_status='approved'
  ) then raise exception 'Choose an approved active driver.'; end if;

  v_holder:=coalesce(nullif(p_payload->>'collection_holder',''),'driver');
  v_customer_fare:=coalesce(nullif(p_payload->>'customer_fare','')::numeric,0);
  v_customer_collected:=coalesce(nullif(p_payload->>'customer_amount_collected','')::numeric,0);
  v_owner_income:=case when v_holder='vendor' then coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0) else greatest(v_customer_fare-coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0)-coalesce(nullif(p_payload->>'commission_payable','')::numeric,0),0) end;
  v_vendor_amount:=greatest(coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0));
  v_vendor_direction:=case
    when coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0)>0 then 'payable_to_vendor'
    when coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0)>0 then 'receivable_from_vendor'
    else 'none' end;
  v_instruction:=case
    when v_holder='vendor' then 'DO NOT COLLECT FROM CUSTOMER. Vendor will collect and remit the agreed amount to BOWT.'
    when v_holder='admin' then 'DO NOT COLLECT FROM CUSTOMER. BOWT Office/Admin will collect.'
    when v_holder='customer_online' then 'DO NOT COLLECT CASH. Customer online payment must be verified by BOWT Admin.'
    when v_holder='driver' then 'Collect ₹'||to_char(coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),'FM999,999,990.00')||' from the customer. Report the actual amount in the BOWT app.'
    else 'No customer collection is assigned to the driver. Follow the Admin instruction.' end;

  insert into public.bookings(
    created_by,booking_source,vehicle_source,service_type,pickup_at,
    pickup_location,pickup_map_url,pickup_city,
    customer_id,customer_name,customer_mobile,
    drop_location,drop_city,visit_locations,rental_hours,rental_km_limit,
    vehicle_id,market_vehicle_details,vendor_id,vendor_name_snapshot,vendor_mobile_snapshot,
    assigned_vendor_id,payment_mode,customer_cash_to_collect,commission_payable,booking_cost_to_us,
    vendor_receivable,supplier_payable,estimated_income,collection_holder,notes,assigned_driver_id
  ) values(
    (select auth.uid()),p_payload->>'booking_source',p_payload->>'vehicle_source',p_payload->>'service_type',
    (p_payload->>'pickup_at')::timestamptz,
    nullif(trim(p_payload->>'pickup_location'),''),nullif(trim(p_payload->>'pickup_map_url'),''),nullif(trim(p_payload->>'pickup_city'),''),
    v_customer_id,trim(p_payload->'customer'->>'name'),trim(p_payload->'customer'->>'mobile'),
    nullif(trim(p_payload->>'drop_location'),''),nullif(trim(p_payload->>'drop_city'),''),coalesce(p_payload->'visit_locations','[]'::jsonb),
    nullif(p_payload->>'rental_hours','')::numeric,nullif(p_payload->>'rental_km_limit','')::numeric,
    nullif(p_payload->>'vehicle_id','')::uuid,nullif(trim(p_payload->>'market_vehicle_details'),''),
    v_vendor_id,case when v_vendor_id is null then 'Own' else trim(p_payload->'vendor'->>'name') end,
    case when v_vendor_id is null then null else trim(p_payload->'vendor'->>'mobile') end,
    v_assigned_vendor_id,p_payload->>'payment_mode',
    coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),
    coalesce(nullif(p_payload->>'commission_payable','')::numeric,0),
    coalesce(nullif(p_payload->>'booking_cost_to_us','')::numeric,0),
    coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0),
    coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),
    v_owner_income,v_holder,
    nullif(trim(p_payload->>'notes'),''),v_driver_id
  )
  returning id,booking_code into v_booking_id,v_booking_code;

  insert into public.booking_financials(
    booking_id,customer_id,vendor_settlement_party_id,owner_agreed_income,customer_fare,
    customer_amount_reported,customer_amount_collected,customer_collection_mode,collection_holder,
    vendor_settlement_direction,vendor_settlement_amount,driver_collection_required,
    collection_status,payment_instruction,financial_review_status
  ) values(
    v_booking_id,v_customer_id,coalesce(v_assigned_vendor_id,v_vendor_id),v_owner_income,v_customer_fare,
    0,v_customer_collected,coalesce(nullif(p_payload->>'payment_mode',''),'cash'),v_holder,
    v_vendor_direction,v_vendor_amount,
    v_holder='driver' and coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0)>0,
    case when v_holder='vendor' and coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0)>0 then 'vendor_collected'
         when v_customer_collected>0 and v_customer_fare>0 and v_customer_collected>=v_customer_fare then 'collected'
         when v_customer_collected>0 then 'partially_collected'
         else 'pending' end,
    v_instruction,'pending'
  );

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
$function$

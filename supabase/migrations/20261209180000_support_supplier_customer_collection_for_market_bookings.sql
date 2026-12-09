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
  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then raise exception 'Vendor Booking + Market Vehicle requires separate vendor and supplier ledgers; booking blocked to prevent incorrect settlement.'; end if;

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
  v_owner_income:=case when v_holder='vendor' then coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0) when v_holder='supplier' then greatest(v_customer_fare-coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),0) else greatest(v_customer_fare-coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0)-coalesce(nullif(p_payload->>'commission_payable','')::numeric,0),0) end;
  v_vendor_amount:=case when v_holder='supplier' then greatest(v_customer_fare-coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),0) else greatest(coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0),coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0)) end;
  v_vendor_direction:=case
    when v_holder='supplier' and coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0)>0 then 'receivable_from_vendor'
    when coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0)>0 then 'payable_to_vendor'
    when coalesce(nullif(p_payload->>'vendor_receivable','')::numeric,0)>0 then 'receivable_from_vendor'
    else 'none' end;
  v_instruction:=case
    when v_holder='vendor' then 'DO NOT COLLECT FROM CUSTOMER. Vendor will collect and remit the agreed amount to BOWT.'
    when v_holder='supplier' then 'SUPPLIER DRIVER COLLECTS FROM CUSTOMER. BOWT Driver must not collect; Supplier owes the agreed BOWT margin.'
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
         when v_holder='supplier' then 'supplier_collects'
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
;
CREATE OR REPLACE FUNCTION private.validate_booking_financial_terms()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_vendor record;
  v_booking public.bookings%rowtype;
  v_payable numeric:=0;
begin
  select * into v_booking from public.bookings b where b.id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;
  new.commission_payable:=coalesce(v_booking.commission_payable,0);
  new.driver_collection_amount:=coalesce(v_booking.customer_cash_to_collect,0);
  if new.driver_collection_required and new.customer_fare<=0 then
    raise exception 'Customer Fare is required when the driver must collect payment.';
  end if;
  if new.collection_holder='driver' and v_booking.payment_mode='cash' and new.customer_fare>0 and new.driver_collection_amount<=0 then
    raise exception 'Enter the cash amount the driver must collect, or change the payment collector.';
  end if;
  if new.driver_collection_amount>new.customer_fare and new.customer_fare>0 then
    raise exception 'Driver collection amount cannot exceed the customer fare.';
  end if;
  if new.customer_amount_reported+new.customer_amount_collected>new.customer_fare and new.customer_fare>0 then
    raise exception 'Reported and verified customer collection cannot exceed the customer fare.';
  end if;
  if new.vendor_settlement_direction<>'none' then
    if new.vendor_settlement_party_id is null or new.vendor_settlement_amount<=0 then
      raise exception 'Vendor settlement requires a registered vendor record and a positive amount.';
    end if;
    select v.user_id,v.is_active,v.verification_status into v_vendor
    from public.vendors v where v.id=new.vendor_settlement_party_id;
    if not found or not v_vendor.is_active or v_vendor.verification_status<>'approved' then
      raise exception 'Vendor settlement must be linked to an active, approved vendor record.';
    end if;
  end if;
  if new.collection_holder in ('vendor','supplier') then
    if new.vendor_settlement_direction<>'receivable_from_vendor' then
      raise exception 'Vendor/Supplier collection requires a receivable settlement linked to that party.';
    end if;
    if abs(new.owner_agreed_income-new.vendor_settlement_amount)>0.01 then
      raise exception 'Vendor/Supplier collection amount must equal the agreed BOWT income.';
    end if;
  else
    if new.vendor_settlement_direction='receivable_from_vendor' then
      raise exception 'Vendor/Supplier receivable requires that party to be the customer payment collector.';
    end if;
    v_payable:=case when new.vendor_settlement_direction='payable_to_vendor' then new.vendor_settlement_amount else 0 end;
    if new.customer_fare>0 and abs(new.customer_fare-(new.owner_agreed_income+v_payable+new.commission_payable))>0.01 then
      raise exception 'Customer Fare must equal BOWT agreed income plus vendor payable plus commission payable.';
    end if;
    if new.customer_fare=0 and new.owner_agreed_income+v_payable+new.commission_payable>0 then
      raise exception 'Enter Customer Fare before saving income, vendor payable or commission.';
    end if;
  end if;
  return new;
end;
$function$
;
CREATE OR REPLACE FUNCTION private.post_booking_financial_terms()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_booking public.bookings%rowtype;
  v_account uuid;
  v_status text;
  v_name text;
  v_mobile text;
begin
  select * into v_booking from public.bookings where id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;
  if exists(select 1 from public.ledger_entries where booking_id=new.booking_id and status='posted' and source_key like 'booking:%') then
    raise exception 'Posted booking financials are locked. Use a separate adjustment entry.';
  end if;
  delete from public.ledger_entries where booking_id=new.booking_id and status='pending' and source_key like 'booking:%';
  v_status:=case when v_booking.status='completed' then 'posted' else 'pending' end;

  if new.collection_holder not in ('vendor','supplier') and new.customer_fare>0 then
    select c.name,c.mobile into v_name,v_mobile from public.customers c where c.id=new.customer_id;
    v_account:=private.ensure_ledger_account('customer',new.customer_id,coalesce(v_name,v_booking.customer_name),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Customer receivable · '||v_booking.booking_code,new.customer_fare,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':customer');
  end if;
  if new.vendor_settlement_direction='payable_to_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor payable · '||v_booking.booking_code,0,new.vendor_settlement_amount,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  elsif new.vendor_settlement_direction='receivable_from_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor receivable · '||v_booking.booking_code,new.vendor_settlement_amount,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  end if;
  if new.commission_payable>0 then
    if v_booking.booking_source='vendor' and v_booking.vehicle_source='own' and new.vendor_settlement_party_id is not null then
      select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
      v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
      perform private.post_ledger_line(v_account,new.booking_id,'Vendor commission payable · '||v_booking.booking_code,0,new.commission_payable,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor_commission');
    else
      v_account:=private.ensure_ledger_account('other',null,'Commission Payable',null);
      perform private.post_ledger_line(v_account,new.booking_id,'Commission payable · '||v_booking.booking_code,0,new.commission_payable,v_status,v_booking.created_by,'booking:'||new.booking_id||':commission');
    end if;
  end if;
  if new.owner_agreed_income>0 then
    v_account:=private.ensure_ledger_account('owner',null,'BOWT Operating Revenue',null);
    perform private.post_ledger_line(v_account,new.booking_id,'BOWT agreed trip income · '||v_booking.booking_code,0,new.owner_agreed_income,v_status,v_booking.created_by,'booking:'||new.booking_id||':revenue');
  end if;
  return new;
end;
$function$
;
alter table public.bookings drop constraint if exists bookings_collection_holder_check;
alter table public.bookings add constraint bookings_collection_holder_check check (collection_holder = any (array['driver','admin','vendor','supplier','customer_online','other','none']));
alter table public.booking_financials drop constraint if exists booking_financials_collection_holder_check;
alter table public.booking_financials add constraint booking_financials_collection_holder_check check (collection_holder = any (array['driver','admin','vendor','supplier','customer_online','other','none']));
alter table public.booking_financials drop constraint if exists booking_financials_collection_status_check;
alter table public.booking_financials add constraint booking_financials_collection_status_check check (collection_status = any (array['pending','reported_pending_verification','partially_collected','collected','vendor_collected','supplier_collects','prepaid','waived','disputed']));

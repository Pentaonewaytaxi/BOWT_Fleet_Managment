-- Complete the dual-party Vendor Booking + Supplier Vehicle scenario without overloading
-- booking_financials' single legacy party field. The new settlement legs are posted independently.

create or replace function private.validate_booking_financial_terms()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare v_booking public.bookings%rowtype; v_party record; v_payable numeric:=0; v_commission numeric:=0;
begin
  select * into v_booking from public.bookings where id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;

  -- Scenario 4 is intentionally represented by two independent settlement legs.
  if v_booking.booking_source='vendor' and v_booking.vehicle_source='market' then
    if new.customer_fare=0 and new.financial_review_status='pending' and new.vendor_settlement_direction='none' then return new; end if;
    if new.vendor_settlement_direction<>'none' or new.vendor_settlement_party_id is not null
       or new.owner_agreed_income<>0 or new.commission_payable<>0 then
      raise exception 'Scenario 4 must be posted through separate Vendor and Supplier settlement legs.';
    end if;
    if new.customer_fare<=0 then raise exception 'Customer fare is required for Scenario 4.'; end if;
    if new.collection_holder not in ('supplier','none') then
      raise exception 'Scenario 4 collection must be Supplier or No Customer Collection.';
    end if;
    return new;
  end if;

  select coalesce(b.commission_payable,0) into v_commission from public.bookings b where b.id=new.booking_id;
  new.commission_payable:=v_commission;
  if new.driver_collection_required and new.customer_fare<=0 then
    raise exception 'Customer Fare is required when the driver must collect payment.';
  end if;
  if new.customer_amount_reported+new.customer_amount_collected>new.customer_fare and new.customer_fare>0 then
    raise exception 'Reported and verified customer collection cannot exceed the customer fare.';
  end if;
  if v_booking.booking_source='vendor' and v_booking.vehicle_source='own' and new.vendor_settlement_party_id is not null then
    select v.id,v.is_active,v.verification_status,v.party_roles into v_party
      from public.vendors v where v.id=new.vendor_settlement_party_id;
    if not found or not v_party.is_active or v_party.verification_status<>'approved' or not ('vendor'=any(v_party.party_roles)) then
      raise exception 'Vendor booking party must be an active approved Vendor.';
    end if;
  end if;
  if new.vendor_settlement_direction<>'none' then
    if new.vendor_settlement_party_id is null or new.vendor_settlement_amount<=0 then
      raise exception 'Party settlement requires a registered party and a positive amount.';
    end if;
    select v.id,v.is_active,v.verification_status,v.party_roles into v_party
      from public.vendors v where v.id=new.vendor_settlement_party_id;
    if not found or not v_party.is_active or v_party.verification_status not in ('approved','pending') then
      raise exception 'Settlement party must be an active registered party.';
    end if;
    if v_booking.vehicle_source='market' and not ('supplier'=any(v_party.party_roles)) then
      raise exception 'Market vehicle settlement must use a Supplier party.';
    end if;
    if v_booking.booking_source='vendor' and v_booking.vehicle_source='own'
       and not ('vendor'=any(v_party.party_roles)) then
      raise exception 'Vendor booking settlement must use a Vendor party.';
    end if;
  end if;
  if new.collection_holder in ('vendor','supplier') then
    if new.vendor_settlement_direction<>'receivable_from_vendor' then
      raise exception 'When a Vendor or Supplier collects from the customer, set the party receivable.';
    end if;
    if abs(new.owner_agreed_income-new.vendor_settlement_amount)>0.01 then
      raise exception 'Party collection amount must equal the agreed BOWT income.';
    end if;
  else
    v_payable:=case when new.vendor_settlement_direction='payable_to_vendor' then new.vendor_settlement_amount else 0 end;
    if new.customer_fare>0 and abs(new.customer_fare-(new.owner_agreed_income+v_payable+new.commission_payable))>0.01 then
      raise exception 'Customer Fare must equal BOWT agreed income plus party payable plus commission.';
    end if;
    if new.customer_fare=0 and new.owner_agreed_income+v_payable+new.commission_payable>0 then
      raise exception 'Enter Customer Fare before saving income, party payable or commission.';
    end if;
  end if;
  return new;
end;
$$;

create or replace function private.post_booking_financial_terms()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_booking public.bookings%rowtype; v_account uuid; v_status text; v_name text; v_mobile text;
begin
  select * into v_booking from public.bookings where id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;
  if v_booking.booking_source='vendor' and v_booking.vehicle_source='market' then
    return new;
  end if;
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
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Party'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Party payable · '||v_booking.booking_code,0,new.vendor_settlement_amount,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  elsif new.vendor_settlement_direction='receivable_from_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Party'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Party receivable · '||v_booking.booking_code,new.vendor_settlement_amount,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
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
$$;

create or replace function public.create_booking_v2(p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_customer_id uuid; v_vendor_id uuid; v_supplier_id uuid; v_booking_id uuid; v_booking_code text;
  v_stop jsonb; v_stop_order integer:=0; v_driver_id uuid; v_holder text;
  v_customer_fare numeric; v_supplier_amount numeric; v_vendor_amount numeric;
  v_owner_income numeric; v_commission numeric:=0; v_settlement_party uuid;
  v_direction text:='none'; v_settlement_amount numeric:=0; v_instruction text;
  v_assigned_vendor_id uuid; v_financial_party uuid; v_status text; v_delta numeric;
  v_trip_days numeric; v_trip_km numeric; v_nights integer:=0; v_round_trip_type text; v_round_trip_estimate numeric:=0;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  if coalesce(auth.jwt()->'app_metadata'->>'role','')<>'admin' then raise exception 'Only Admin can create office bookings.'; end if;
  if p_payload->>'booking_source' not in ('own','vendor') or p_payload->>'vehicle_source' not in ('own','market') then raise exception 'Invalid booking source.';
  end if;
  if p_payload->>'service_type' not in ('local_pickup_drop','local_rental','one_way_drop','return_trip') then raise exception 'Invalid service type.'; end if;
  if p_payload->>'service_type' in ('local_pickup_drop','one_way_drop') and coalesce(nullif(btrim(p_payload->>'drop_location'),''),nullif(btrim(p_payload->>'drop_city'),'')) is null then raise exception 'Drop City / Location is required.'; end if;
  v_customer_fare:=coalesce(nullif(p_payload->>'customer_fare','')::numeric,0);
  v_supplier_amount:=coalesce(nullif(p_payload->>'supplier_payable','')::numeric,0);
  v_vendor_amount:=coalesce(nullif(p_payload->>'vendor_amount','')::numeric,0);
  v_holder:=coalesce(nullif(p_payload->>'collection_holder',''),'driver');
  if v_customer_fare<0 or v_supplier_amount<0 or v_vendor_amount<0 then raise exception 'Amounts cannot be negative.'; end if;
  if p_payload->>'booking_source'='vendor' then
    if nullif(btrim(p_payload->'vendor'->>'name'),'') is null or nullif(btrim(p_payload->'vendor'->>'mobile'),'') is null then
      raise exception 'Vendor name and mobile are required.';
    end if;
    insert into public.vendors(name,mobile,party_roles,is_active,verification_status)
    values(btrim(p_payload->'vendor'->>'name'),'+91'||right(regexp_replace(btrim(p_payload->'vendor'->>'mobile'),'[^0-9]','','g'),10),array['vendor']::text[],true,'approved')
    on conflict(mobile) do update set name=excluded.name,
      party_roles=(select array_agg(distinct r order by r) from unnest(public.vendors.party_roles||excluded.party_roles) r)
    returning id into v_vendor_id;
  end if;
  if p_payload->>'vehicle_source'='market' then
    if nullif(p_payload->>'assigned_vendor_id','') is not null then
      select id into v_supplier_id from public.vendors
       where id=(p_payload->>'assigned_vendor_id')::uuid and 'supplier'=any(party_roles);
      if v_supplier_id is null then raise exception 'Selected market partner is not registered as a Supplier.'; end if;
    else
      if nullif(btrim(p_payload->'supplier'->>'name'),'') is null or nullif(btrim(p_payload->'supplier'->>'mobile'),'') is null then
        raise exception 'Supplier name and mobile are required for a market vehicle.';
      end if;
      insert into public.vendors(name,mobile,party_roles,is_active,verification_status)
      values(btrim(p_payload->'supplier'->>'name'),'+91'||right(regexp_replace(btrim(p_payload->'supplier'->>'mobile'),'[^0-9]','','g'),10),array['supplier']::text[],true,'approved')
      on conflict(mobile) do update set name=excluded.name,
        party_roles=(select array_agg(distinct r order by r) from unnest(public.vendors.party_roles||excluded.party_roles) r)
      returning id into v_supplier_id;
    end if;
    v_assigned_vendor_id:=v_supplier_id;
  end if;
  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='own' and (v_customer_fare<=0 or v_vendor_amount<=0) then
    raise exception 'Vendor Booking requires Customer Fare and Vendor Amount.';
  end if;
  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then
    if v_customer_fare<=0 or v_vendor_amount<=0 or v_supplier_amount<=0 then
      raise exception 'Scenario 4 requires Customer Fare, Vendor Amount and Supplier Amount.';
    end if;
    if v_holder not in ('supplier','none') then raise exception 'Scenario 4 collection must be Supplier or No Customer Collection.'; end if;
  end if;
  if p_payload->>'booking_source'='own' and p_payload->>'vehicle_source'='market' and v_supplier_amount<=0 then
    raise exception 'Supplier Amount is required for a market vehicle.';
  end if;
  if v_holder='supplier' and p_payload->>'vehicle_source'<>'market' then raise exception 'Supplier collection requires a market vehicle.'; end if;
  if v_holder='vendor' and p_payload->>'booking_source'<>'vendor' then raise exception 'Vendor collection requires a vendor booking.'; end if;

  if p_payload->>'service_type'='return_trip' then
    v_trip_days:=nullif(p_payload->>'trip_days','')::numeric;
    v_trip_km:=nullif(p_payload->>'estimated_trip_km','')::numeric;
    v_nights:=coalesce(nullif(p_payload->>'night_count','')::integer,0);
    v_round_trip_type:=coalesce(nullif(btrim(p_payload->>'round_trip_vehicle_type'),''),'Sedan');
    v_round_trip_estimate:=private.calculate_round_trip_estimate(v_round_trip_type,v_trip_days,v_trip_km,v_nights,
      (p_payload->>'pickup_at')::timestamptz::date);
  end if;
  v_driver_id:=nullif(p_payload->>'assigned_driver_id','')::uuid;
  if v_driver_id is not null and not exists(select 1 from public.profiles p where p.user_id=v_driver_id and p.role='driver' and p.is_active and p.registration_status='approved') then
    raise exception 'Choose an approved active driver.';
  end if;
  insert into public.customers(name,mobile)
  values(btrim(p_payload->'customer'->>'name'),btrim(p_payload->'customer'->>'mobile'))
  on conflict(mobile) do update set name=excluded.name returning id into v_customer_id;

  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then
    v_owner_income:=0; v_commission:=0; v_direction:='none'; v_settlement_amount:=0; v_financial_party:=null;
  elsif p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='own' then
    v_owner_income:=v_vendor_amount;
    if v_holder='vendor' then v_direction:='receivable_from_vendor';v_settlement_amount:=v_vendor_amount;v_financial_party:=v_vendor_id;
    else v_direction:='none';v_settlement_amount:=0;v_financial_party:=v_vendor_id;v_commission:=greatest(v_customer_fare-v_vendor_amount,0); end if;
  elsif p_payload->>'vehicle_source'='market' then
    if v_holder='supplier' then
      v_owner_income:=greatest(v_customer_fare-v_supplier_amount,0);v_direction:='receivable_from_vendor';v_settlement_amount:=v_owner_income;
    else
      v_owner_income:=greatest(v_customer_fare-v_supplier_amount,0);v_direction:='payable_to_vendor';v_settlement_amount:=v_supplier_amount;
    end if;
    v_financial_party:=v_supplier_id;
  else
    v_owner_income:=v_customer_fare;v_direction:='none';v_settlement_amount:=0;v_financial_party:=null;
  end if;
  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='own' and v_holder<>'vendor' and v_vendor_amount>v_customer_fare then
    raise exception 'Vendor Amount cannot exceed Customer Fare when BOWT/Driver collects.';
  end if;
  if p_payload->>'vehicle_source'='market' and p_payload->>'booking_source'='own' and v_holder='supplier' and v_customer_fare<=v_supplier_amount then
    raise exception 'Customer Fare must exceed Supplier Amount when Supplier collects.';
  end if;

  v_instruction:=case
    when v_holder='vendor' then 'DO NOT COLLECT FROM CUSTOMER. Vendor will collect and remit the agreed amount to BOWT.'
    when v_holder='supplier' then 'SUPPLIER DRIVER COLLECTS FROM CUSTOMER. BOWT Driver must not collect; Supplier settlement is recorded separately.'
    when v_holder='admin' then 'DO NOT COLLECT FROM CUSTOMER. BOWT Office/Admin will collect.'
    when v_holder='customer_online' then 'DO NOT COLLECT CASH. Customer online payment must be verified by BOWT Admin.'
    when v_holder='driver' then 'Collect ₹'||to_char(coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),'FM999,999,990.00')||' from the customer. Report the actual amount in the BOWT app.'
    else 'No customer collection is assigned to the driver. Follow the Admin instruction.' end;

  insert into public.bookings(created_by,booking_source,vehicle_source,service_type,pickup_at,pickup_location,pickup_map_url,pickup_city,
    customer_id,customer_name,customer_mobile,drop_location,drop_city,visit_locations,rental_hours,rental_km_limit,
    vehicle_id,market_vehicle_details,vendor_id,vendor_name_snapshot,vendor_mobile_snapshot,assigned_vendor_id,
    trip_days,estimated_trip_km,night_count,round_trip_vehicle_type,round_trip_estimate,payment_mode,customer_cash_to_collect,commission_payable,booking_cost_to_us,vendor_receivable,supplier_payable,
    estimated_income,collection_holder,notes,assigned_driver_id)
  values(auth.uid(),p_payload->>'booking_source',p_payload->>'vehicle_source',p_payload->>'service_type',
    (p_payload->>'pickup_at')::timestamptz,nullif(btrim(p_payload->>'pickup_location'),''),nullif(btrim(p_payload->>'pickup_map_url'),''),
    nullif(btrim(p_payload->>'pickup_city'),''),v_customer_id,btrim(p_payload->'customer'->>'name'),btrim(p_payload->'customer'->>'mobile'),
    coalesce(nullif(btrim(p_payload->>'drop_location'),''),nullif(btrim(p_payload->>'drop_city'),'')),nullif(btrim(p_payload->>'drop_city'),''),coalesce(p_payload->'visit_locations','[]'::jsonb),
    nullif(p_payload->>'rental_hours','')::numeric,nullif(p_payload->>'rental_km_limit','')::numeric,
    nullif(p_payload->>'vehicle_id','')::uuid,nullif(btrim(p_payload->>'market_vehicle_details'),''),
    v_vendor_id,case when v_vendor_id is not null then (select name from public.vendors where id=v_vendor_id) when v_supplier_id is not null then (select name from public.vendors where id=v_supplier_id) else 'Own' end,
    case when v_vendor_id is not null then (select mobile from public.vendors where id=v_vendor_id) when v_supplier_id is not null then (select mobile from public.vendors where id=v_supplier_id) else null end,
    v_assigned_vendor_id,v_trip_days,v_trip_km,v_nights,v_round_trip_type,v_round_trip_estimate,p_payload->>'payment_mode',coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0),
    v_commission,coalesce(nullif(p_payload->>'booking_cost_to_us','')::numeric,0),
    case when v_holder='vendor' then v_vendor_amount when p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' and v_holder='none' then v_vendor_amount when p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' and v_holder='supplier' then greatest(v_vendor_amount-v_customer_fare,0) else 0 end,
    case when v_holder='supplier' then greatest(v_supplier_amount-v_customer_fare,0) else v_supplier_amount end,v_owner_income,v_holder,
    nullif(btrim(p_payload->>'notes'),''),v_driver_id)
  returning id,booking_code into v_booking_id,v_booking_code;

  insert into public.booking_financials(booking_id,customer_id,vendor_settlement_party_id,owner_agreed_income,customer_fare,
    customer_amount_reported,customer_amount_collected,customer_collection_mode,collection_holder,
    vendor_settlement_direction,vendor_settlement_amount,driver_collection_required,collection_status,payment_instruction,
    financial_review_status,commission_payable)
  values(v_booking_id,v_customer_id,v_financial_party,v_owner_income,v_customer_fare,0,0,
    coalesce(nullif(p_payload->>'payment_mode',''),'cash'),v_holder,v_direction,v_settlement_amount,
    v_holder='driver' and coalesce(nullif(p_payload->>'customer_cash_to_collect','')::numeric,0)>0,
    case when v_holder='vendor' then 'vendor_collected' when v_holder='supplier' then 'supplier_collects' else 'pending' end,
    v_instruction,'pending',v_commission);

  for v_stop in select value from jsonb_array_elements(coalesce(p_payload->'visit_locations','[]'::jsonb))
  loop
    v_stop_order:=v_stop_order+1;
    if jsonb_typeof(v_stop)='object' then
      insert into public.booking_stops(booking_id,stop_order,location,city,notes)
      values(v_booking_id,v_stop_order,btrim(v_stop->>'location'),nullif(btrim(v_stop->>'city'),''),nullif(btrim(v_stop->>'notes'),''));
    else
      insert into public.booking_stops(booking_id,stop_order,location)
      values(v_booking_id,v_stop_order,btrim(v_stop#>>'{}'));
    end if;
  end loop;

  if p_payload->>'booking_source'='vendor' and p_payload->>'vehicle_source'='market' then
    if v_holder='supplier' then
      v_delta:=abs(v_customer_fare-v_vendor_amount);
      if v_delta>0 then
        perform public.admin_record_booking_settlement_leg(v_booking_id,v_vendor_id,'vendor',
          case when v_customer_fare>v_vendor_amount then 'payable_to_party' else 'receivable_from_party' end,
          v_delta,'Vendor commission / settlement · '||v_booking_code);
      end if;
      v_delta:=abs(v_customer_fare-v_supplier_amount);
      if v_delta>0 then
        perform public.admin_record_booking_settlement_leg(v_booking_id,v_supplier_id,'supplier',
          case when v_customer_fare>v_supplier_amount then 'receivable_from_party' else 'payable_to_party' end,
          v_delta,'Supplier collection settlement · '||v_booking_code);
      end if;
    else
      perform public.admin_record_booking_settlement_leg(v_booking_id,v_vendor_id,'vendor','receivable_from_party',v_vendor_amount,'Vendor amount receivable · '||v_booking_code);
      perform public.admin_record_booking_settlement_leg(v_booking_id,v_supplier_id,'supplier','payable_to_party',v_supplier_amount,'Supplier amount payable · '||v_booking_code);
    end if;
  end if;
  return jsonb_build_object('id',v_booking_id,'booking_code',v_booking_code,'round_trip_estimate',v_round_trip_estimate);
end;
$$;

revoke all on function public.create_booking_v2(jsonb) from public;
grant execute on function public.create_booking_v2(jsonb) to authenticated;

-- Keep settlement-leg lifecycle in step with the booking's own ledger lifecycle.
create or replace function private.sync_booking_settlement_leg_status()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status='completed' and old.status is distinct from 'completed' then
    update public.booking_settlement_legs set status='posted' where booking_id=new.id and status='pending';
  elsif new.status='cancelled' and old.status is distinct from 'cancelled' then
    update public.booking_settlement_legs set status='reversed' where booking_id=new.id and status in ('pending','posted');
  end if;
  return new;
end;
$$;
drop trigger if exists bookings_sync_settlement_legs on public.bookings;
create trigger bookings_sync_settlement_legs after update of status on public.bookings
for each row execute function private.sync_booking_settlement_leg_status();

-- Admin finalizes the commercial terms of a partner-submitted booking. The operation is
-- atomic: booking terms, booking_financials and any dual settlement legs commit together.
create or replace function public.admin_complete_partner_booking(
  p_booking_id uuid,
  p_customer_fare numeric,
  p_vendor_amount numeric default 0,
  p_supplier_amount numeric default 0,
  p_collection_holder text default 'driver',
  p_payment_mode text default 'cash',
  p_supplier_party_id uuid default null,
  p_customer_cash_to_collect numeric default 0
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid:=auth.uid(); v_booking public.bookings%rowtype; v_fin public.booking_financials%rowtype;
  v_vendor_id uuid; v_supplier_id uuid; v_party_id uuid;
  v_owner_income numeric:=0; v_commission numeric:=0; v_direction text:='none'; v_amount numeric:=0;
  v_instruction text; v_collection_status text:='pending'; v_delta numeric;
begin
  if v_uid is null or not private.is_admin() then raise exception 'Admin access required.'; end if;
  if p_customer_fare is null or p_customer_fare<=0 then raise exception 'Customer Fare must be greater than zero.'; end if;
  if coalesce(p_vendor_amount,0)<0 or coalesce(p_supplier_amount,0)<0 or coalesce(p_customer_cash_to_collect,0)<0 then
    raise exception 'Amounts cannot be negative.';
  end if;
  if p_collection_holder not in ('driver','admin','vendor','supplier','customer_online','other','none') then
    raise exception 'Invalid customer collection holder.';
  end if;
  if p_payment_mode not in ('cash','online') then raise exception 'Invalid payment mode.'; end if;
  select * into v_booking from public.bookings where id=p_booking_id for update;
  if not found then raise exception 'Booking not found.'; end if;
  select * into v_fin from public.booking_financials where booking_id=p_booking_id for update;
  if not found then raise exception 'Booking financial shell not found.'; end if;
  if v_fin.financial_review_status<>'pending' or v_fin.customer_fare<>0 then
    raise exception 'Booking financial terms have already been reviewed. Use a separate adjustment note.';
  end if;
  if exists(select 1 from public.booking_settlement_legs where booking_id=p_booking_id) then
    raise exception 'Settlement legs already exist for this booking.';
  end if;
  v_vendor_id:=v_booking.vendor_id;
  v_supplier_id:=coalesce(p_supplier_party_id,v_booking.assigned_vendor_id);
  if v_booking.booking_source='vendor' and v_vendor_id is null then raise exception 'Vendor party is missing.'; end if;
  if v_booking.booking_source='vendor' and not exists(select 1 from public.vendors where id=v_vendor_id and is_active and verification_status='approved' and 'vendor'=any(party_roles)) then raise exception 'Booking party must be an active approved Vendor.'; end if;
  if v_booking.vehicle_source='market' then
    if v_supplier_id is null then raise exception 'Select a Supplier party for the market vehicle.'; end if;
    if not exists(select 1 from public.vendors where id=v_supplier_id and is_active and verification_status='approved' and 'supplier'=any(party_roles)) then
      raise exception 'Selected party must be an active approved Supplier.';
    end if;
  end if;

  if v_booking.booking_source='vendor' and v_booking.vehicle_source='market' then
    if coalesce(p_vendor_amount,0)<=0 or coalesce(p_supplier_amount,0)<=0 then
      raise exception 'Scenario 4 requires Vendor Amount and Supplier Amount.';
    end if;
    if p_collection_holder not in ('supplier','none') then
      raise exception 'Scenario 4 collection must be Supplier or No Customer Collection.';
    end if;
    v_owner_income:=0;v_commission:=0;v_party_id:=null;v_direction:='none';v_amount:=0;
    if p_collection_holder='supplier' then v_collection_status:='supplier_collects'; end if;
    v_instruction:=case when p_collection_holder='supplier'
      then 'SUPPLIER DRIVER COLLECTS FROM CUSTOMER. Supplier and Vendor settlements are posted separately; BOWT Driver must not collect.'
      else 'NO CUSTOMER COLLECTION. BOWT will collect the Vendor Amount and settle the Supplier Amount.' end;
  elsif v_booking.booking_source='vendor' and v_booking.vehicle_source='own' then
    if coalesce(p_vendor_amount,0)<=0 or p_vendor_amount>p_customer_fare then
      raise exception 'Vendor Amount must be positive and cannot exceed Customer Fare.';
    end if;
    v_owner_income:=p_vendor_amount;v_party_id:=v_vendor_id;
    if p_collection_holder='vendor' then
      v_direction:='receivable_from_vendor';v_amount:=p_vendor_amount;v_collection_status:='vendor_collected';
    else
      v_direction:='none';v_amount:=0;v_commission:=p_customer_fare-p_vendor_amount;
    end if;
    v_instruction:=case when p_collection_holder='vendor'
      then 'DO NOT COLLECT FROM CUSTOMER. Vendor collects and remits the agreed amount to BOWT.'
      else 'Collect only the amount shown by BOWT. Vendor commission is recorded in the Vendor ledger.' end;
  elsif v_booking.vehicle_source='market' then
    if coalesce(p_supplier_amount,0)<=0 or p_supplier_amount>p_customer_fare then
      raise exception 'Supplier Amount must be positive and cannot exceed Customer Fare.';
    end if;
    v_party_id:=v_supplier_id;
    if p_collection_holder='supplier' then
      v_owner_income:=p_customer_fare-p_supplier_amount;v_direction:='receivable_from_vendor';v_amount:=v_owner_income;v_collection_status:='supplier_collects';
    else
      v_owner_income:=p_customer_fare-p_supplier_amount;v_direction:='payable_to_vendor';v_amount:=p_supplier_amount;
    end if;
    v_instruction:=case when p_collection_holder='supplier'
      then 'SUPPLIER DRIVER COLLECTS FROM CUSTOMER. Supplier owes the BOWT margin; BOWT Driver must not collect.'
      else 'BOWT / Driver collects from customer. BOWT settles the Supplier Amount separately.' end;
  else
    v_owner_income:=p_customer_fare;v_party_id:=null;v_direction:='none';v_amount:=0;
    v_instruction:=case when p_collection_holder='driver'
      then 'Collect ₹'||to_char(p_customer_cash_to_collect,'FM999,999,990.00')||' from the customer and report the actual amount.'
      when p_collection_holder='admin' then 'DO NOT COLLECT FROM CUSTOMER. BOWT Office/Admin will collect.'
      when p_collection_holder='customer_online' then 'DO NOT COLLECT CASH. Customer online payment will be verified by BOWT Admin.'
      else 'Follow the collection instruction recorded by BOWT Admin.' end;
  end if;

  update public.bookings set assigned_vendor_id=case when v_booking.vehicle_source='market' then v_supplier_id else null end,
    customer_cash_to_collect=coalesce(p_customer_cash_to_collect,0),
    payment_mode=p_payment_mode,collection_holder=p_collection_holder,
    commission_payable=v_commission,
    vendor_receivable=case when p_collection_holder='vendor' then coalesce(p_vendor_amount,0)
      when v_booking.booking_source='vendor' and v_booking.vehicle_source='market' and p_collection_holder='none' then coalesce(p_vendor_amount,0)
      when v_booking.booking_source='vendor' and v_booking.vehicle_source='market' and p_collection_holder='supplier' then greatest(coalesce(p_vendor_amount,0)-p_customer_fare,0) else 0 end,
    supplier_payable=case when p_collection_holder='supplier' then greatest(coalesce(p_supplier_amount,0)-p_customer_fare,0) else coalesce(p_supplier_amount,0) end,
    estimated_income=v_owner_income
  where id=p_booking_id;

  update public.booking_financials set
    vendor_settlement_party_id=v_party_id,owner_agreed_income=v_owner_income,customer_fare=p_customer_fare,
    customer_amount_reported=0,customer_amount_collected=0,customer_collection_mode=p_payment_mode,
    collection_holder=p_collection_holder,vendor_settlement_direction=v_direction,
    vendor_settlement_amount=v_amount,driver_collection_required=(p_collection_holder='driver' and p_customer_cash_to_collect>0),
    collection_status=v_collection_status,payment_instruction=v_instruction,
    financial_review_status='reviewed',commission_payable=v_commission,updated_at=now()
  where booking_id=p_booking_id;

  if v_booking.booking_source='vendor' and v_booking.vehicle_source='market' then
    if p_collection_holder='supplier' then
      v_delta:=abs(p_customer_fare-p_vendor_amount);
      if v_delta>0 then perform public.admin_record_booking_settlement_leg(p_booking_id,v_vendor_id,'vendor',
        case when p_customer_fare>p_vendor_amount then 'payable_to_party' else 'receivable_from_party' end,
        v_delta,'Vendor commission / settlement · '||coalesce(v_booking.booking_code,p_booking_id::text)); end if;
      v_delta:=abs(p_customer_fare-p_supplier_amount);
      if v_delta>0 then perform public.admin_record_booking_settlement_leg(p_booking_id,v_supplier_id,'supplier',
        case when p_customer_fare>p_supplier_amount then 'receivable_from_party' else 'payable_to_party' end,
        v_delta,'Supplier collection settlement · '||coalesce(v_booking.booking_code,p_booking_id::text)); end if;
    else
      perform public.admin_record_booking_settlement_leg(p_booking_id,v_vendor_id,'vendor','receivable_from_party',
        p_vendor_amount,'Vendor amount receivable · '||coalesce(v_booking.booking_code,p_booking_id::text));
      perform public.admin_record_booking_settlement_leg(p_booking_id,v_supplier_id,'supplier','payable_to_party',
        p_supplier_amount,'Supplier amount payable · '||coalesce(v_booking.booking_code,p_booking_id::text));
    end if;
  end if;
  return jsonb_build_object('success',true,'booking_id',p_booking_id,'owner_agreed_income',v_owner_income,
    'commission_payable',v_commission,'settlement_direction',v_direction,'settlement_amount',v_amount);
end;
$$;
revoke all on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) from public;
grant execute on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) to authenticated;

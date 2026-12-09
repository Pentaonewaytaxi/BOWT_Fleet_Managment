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

  if new.collection_holder<>'vendor' and new.customer_fare>0 then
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
do $backfill$
declare r record; v_account uuid;
begin
  for r in
    select b.id as booking_id,b.booking_code,f.vendor_settlement_party_id,
           v.name as vendor_name,v.mobile as vendor_mobile
    from public.bookings b
    join public.booking_financials f on f.booking_id=b.id
    left join public.vendors v on v.id=f.vendor_settlement_party_id
    where b.booking_source='vendor'
      and b.vehicle_source='own'
      and f.commission_payable>0
      and f.vendor_settlement_party_id is not null
  loop
    if exists(select 1 from public.ledger_entries le
      where le.booking_id=r.booking_id and le.source_key='booking:'||r.booking_id||':commission')
      and not exists(select 1 from public.ledger_entries le
      where le.booking_id=r.booking_id and le.source_key='booking:'||r.booking_id||':vendor_commission') then
      v_account:=private.ensure_ledger_account('vendor',r.vendor_settlement_party_id,coalesce(r.vendor_name,'Vendor'),r.vendor_mobile);
      update public.ledger_entries
      set account_id=v_account,
          description='Vendor commission payable · '||r.booking_code,
          source_key='booking:'||r.booking_id||':vendor_commission'
      where booking_id=r.booking_id and source_key='booking:'||r.booking_id||':commission';
    end if;
  end loop;
end;
$backfill$;

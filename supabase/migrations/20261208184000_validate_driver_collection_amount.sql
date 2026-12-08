alter table public.booking_financials
  add column if not exists driver_collection_amount numeric not null default 0 check (driver_collection_amount>=0);

create or replace function private.validate_booking_financial_terms()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare v_vendor record; v_booking public.bookings%rowtype; v_payable numeric:=0;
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
      raise exception 'Vendor settlement requires a registered vendor and a positive amount.';
    end if;
    select v.user_id,v.is_active,v.verification_status into v_vendor
    from public.vendors v where v.id=new.vendor_settlement_party_id;
    if not found or v_vendor.user_id is null or not v_vendor.is_active or v_vendor.verification_status<>'approved' then
      raise exception 'Vendor settlement must be linked to an approved BOWT vendor account.';
    end if;
  end if;
  if new.collection_holder='vendor' then
    if new.vendor_settlement_direction<>'receivable_from_vendor' then
      raise exception 'If the vendor collects from the customer, set Vendor Receivable and the approved vendor account.';
    end if;
    if abs(new.owner_agreed_income-new.vendor_settlement_amount)>0.01 then
      raise exception 'Vendor collection amount must equal the agreed BOWT income.';
    end if;
  else
    if new.vendor_settlement_direction='receivable_from_vendor' then
      raise exception 'Vendor receivable requires Vendor as the customer payment collector.';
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
$$;
drop trigger if exists validate_booking_financial_terms on public.booking_financials;
create trigger validate_booking_financial_terms
before insert or update of owner_agreed_income,customer_fare,customer_collection_mode,collection_holder,
vendor_settlement_direction,vendor_settlement_amount,vendor_settlement_party_id,driver_collection_required
on public.booking_financials
for each row execute function private.validate_booking_financial_terms();

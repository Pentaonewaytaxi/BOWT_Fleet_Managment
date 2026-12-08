create or replace function private.validate_booking_financial_terms()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare v_vendor record;
begin
  if new.driver_collection_required and new.customer_fare<=0 then
    raise exception 'Customer Fare is required when the driver must collect payment.';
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
  if new.collection_holder='vendor' and new.vendor_settlement_direction<>'receivable_from_vendor' then
    raise exception 'If the vendor collects from the customer, set Vendor Receivable and the approved vendor account.';
  end if;
  return new;
end;
$$;
drop trigger if exists validate_booking_financial_terms on public.booking_financials;
create trigger validate_booking_financial_terms
before insert or update on public.booking_financials
for each row execute function private.validate_booking_financial_terms();
revoke all on function private.validate_booking_financial_terms() from public,anon,authenticated;

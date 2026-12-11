create or replace function private.validate_booking_settlement_direction()
returns trigger language plpgsql set search_path=''
as $$
begin
  if coalesce(new.supplier_payable,0)<0 or coalesce(new.vendor_receivable,0)<0 then
    raise exception 'Vendor / Supplier settlement amounts cannot be negative.';
  end if;
  if coalesce(new.supplier_payable,0)>0 and coalesce(new.vendor_receivable,0)>0
     and not (new.booking_source='vendor' and new.vehicle_source='market') then
    raise exception 'A single-party booking cannot be both payable and receivable. Vendor + Supplier bookings use separate party settlement legs.';
  end if;
  return new;
end;
$$;

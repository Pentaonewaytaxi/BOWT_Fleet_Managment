create or replace function private.validate_booking_settlement_direction()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if coalesce(new.supplier_payable,0)<0 or coalesce(new.vendor_receivable,0)<0 then
    raise exception 'Vendor settlement amounts cannot be negative.';
  end if;
  if coalesce(new.supplier_payable,0)>0 and coalesce(new.vendor_receivable,0)>0 then
    raise exception 'A booking cannot be both payable to and receivable from the same supplier. Choose one settlement direction.';
  end if;
  return new;
end;
$$;
drop trigger if exists validate_booking_settlement_direction on public.bookings;
create trigger validate_booking_settlement_direction
before insert or update of supplier_payable,vendor_receivable on public.bookings
for each row execute function private.validate_booking_settlement_direction();
revoke all on function private.validate_booking_settlement_direction() from public,anon,authenticated;

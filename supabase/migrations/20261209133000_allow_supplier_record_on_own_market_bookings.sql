alter table public.bookings drop constraint if exists bookings_check;
alter table public.bookings
  add constraint bookings_check
  check (
    (booking_source = 'own' and (vendor_id is null or vehicle_source = 'market'))
    or (booking_source = 'vendor' and vendor_id is not null)
  );
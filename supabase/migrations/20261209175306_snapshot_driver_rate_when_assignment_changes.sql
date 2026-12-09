drop trigger if exists bookings_snapshot_driver_rate on public.bookings;
create trigger bookings_snapshot_driver_rate
before insert or update of assigned_driver_id,service_type,pickup_city,drop_city,pickup_at
on public.bookings
for each row execute function private.snapshot_booking_driver_rate();

create policy "driver reads only assigned vendor vehicles" on public.vehicles
for select to authenticated
using (
  exists(
    select 1 from public.bookings b
    where b.assigned_driver_id=(select auth.uid())
      and b.assigned_vendor_vehicle_id=vehicles.id
  )
);

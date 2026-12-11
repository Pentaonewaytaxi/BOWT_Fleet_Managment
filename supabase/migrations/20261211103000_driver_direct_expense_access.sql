-- Driver can record an expense during general duty, not only while assigned to a booking.
alter table public.expenses alter column booking_id drop not null;
alter table public.fuel_logs alter column booking_id drop not null;

drop policy if exists "insert admin or own assigned expenses" on public.expenses;
create policy "insert admin or own driver expenses"
on public.expenses for insert to authenticated
with check (
  ((select auth.jwt()->'app_metadata'->>'role')='admin')
  or (
    driver_id=(select auth.uid())
    and (
      booking_id is null
      or exists(select 1 from public.bookings b where b.id=expenses.booking_id and b.assigned_driver_id=(select auth.uid()))
    )
  )
);

drop policy if exists "read admin or assigned driver expenses" on public.expenses;
create policy "read admin or own driver expenses"
on public.expenses for select to authenticated
using (
  ((select auth.jwt()->'app_metadata'->>'role')='admin')
  or (
    driver_id=(select auth.uid())
    and (
      booking_id is null
      or exists(select 1 from public.bookings b where b.id=expenses.booking_id and b.assigned_driver_id=(select auth.uid()))
    )
  )
);

drop policy if exists "insert own or admin fuel logs" on public.fuel_logs;
create policy "insert admin or own driver fuel logs"
on public.fuel_logs for insert to authenticated
with check (
  ((select auth.jwt()->'app_metadata'->>'role')='admin')
  or (
    driver_id=(select auth.uid())
    and (
      booking_id is null
      or exists(select 1 from public.bookings b where b.id=fuel_logs.booking_id and b.assigned_driver_id=(select auth.uid()))
    )
  )
);

drop policy if exists "read own or admin fuel logs" on public.fuel_logs;
create policy "read admin or own driver fuel logs"
on public.fuel_logs for select to authenticated
using (
  ((select auth.jwt()->'app_metadata'->>'role')='admin')
  or (
    driver_id=(select auth.uid())
    and (
      booking_id is null
      or exists(select 1 from public.bookings b where b.id=fuel_logs.booking_id and b.assigned_driver_id=(select auth.uid()))
    )
  )
);

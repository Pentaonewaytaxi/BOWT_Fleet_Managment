-- Performance-oriented RLS policy consolidation.
-- Admin authorization uses trusted app_metadata, never user-editable user_metadata.
drop policy if exists "profile self read" on public.profiles;
drop policy if exists "profile admin read" on public.profiles;
drop policy if exists "admin manage profiles" on public.profiles;
create policy "profile read self or admin" on public.profiles for select to authenticated
using (user_id=(select auth.uid()) or ((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin insert profiles" on public.profiles for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin update profiles" on public.profiles for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin delete profiles" on public.profiles for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "admin all bookings" on public.bookings;
drop policy if exists "driver read assigned bookings" on public.bookings;
drop policy if exists "driver update assigned booking status" on public.bookings;
create policy "read admin or assigned driver bookings" on public.bookings for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or assigned_driver_id=(select auth.uid()));
create policy "admin insert bookings" on public.bookings for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin update bookings" on public.bookings for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin delete bookings" on public.bookings for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "admin manage stops" on public.booking_stops;
drop policy if exists "driver read assigned booking stops" on public.booking_stops;
create policy "read admin or assigned driver stops" on public.booking_stops for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or exists(
  select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())
));
create policy "admin insert stops" on public.booking_stops for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin update stops" on public.booking_stops for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin delete stops" on public.booking_stops for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "admin manage payments" on public.payments;
drop policy if exists "driver read own booking payments" on public.payments;
create policy "read admin or assigned driver payments" on public.payments for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or exists(
  select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())
));
create policy "admin insert payments" on public.payments for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin update payments" on public.payments for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
create policy "admin delete payments" on public.payments for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "admin manage expenses" on public.expenses;
drop policy if exists "driver manage own expenses" on public.expenses;
create policy "read admin or assigned driver expenses" on public.expenses for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())))
);
create policy "insert admin or own assigned expenses" on public.expenses for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())))
);
create policy "update admin or own assigned expenses" on public.expenses for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())))
)
with check (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid())))
);
create policy "admin delete expenses" on public.expenses for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

-- Keep admin checks init-plan friendly.
drop policy if exists "admin manage vendors" on public.vendors;
create policy "admin manage vendors" on public.vendors for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin manage customers" on public.customers;
create policy "admin manage customers" on public.customers for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin manage vehicles" on public.vehicles;
create policy "admin manage vehicles" on public.vehicles for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin manage ledger accounts" on public.ledger_accounts;
create policy "admin manage ledger accounts" on public.ledger_accounts for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin manage ledger entries" on public.ledger_entries;
create policy "admin manage ledger entries" on public.ledger_entries for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin read audit" on public.audit_log;
create policy "admin read audit" on public.audit_log for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin insert audit" on public.audit_log;
create policy "admin insert audit" on public.audit_log for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');

create index if not exists audit_log_actor_id_idx on public.audit_log(actor_id);
create index if not exists bookings_created_by_idx on public.bookings(created_by);
create index if not exists bookings_customer_id_idx on public.bookings(customer_id);
create index if not exists bookings_vehicle_id_idx on public.bookings(vehicle_id);
create index if not exists expenses_driver_id_idx on public.expenses(driver_id);
create index if not exists expenses_reviewed_by_idx on public.expenses(reviewed_by);
create index if not exists ledger_entries_booking_id_idx on public.ledger_entries(booking_id);
create index if not exists ledger_entries_created_by_idx on public.ledger_entries(created_by);
create index if not exists ledger_entries_reversal_of_idx on public.ledger_entries(reversal_of);
create index if not exists payments_recorded_by_idx on public.payments(recorded_by);
create index if not exists payments_verified_by_idx on public.payments(verified_by);

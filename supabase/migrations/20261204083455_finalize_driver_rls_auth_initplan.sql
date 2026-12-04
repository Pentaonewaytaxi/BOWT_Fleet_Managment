drop policy if exists "read own or admin attendance" on public.driver_attendance;
create policy "read own or admin attendance" on public.driver_attendance for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()));
drop policy if exists "insert own or admin attendance" on public.driver_attendance;
create policy "insert own or admin attendance" on public.driver_attendance for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()));
drop policy if exists "update own or admin attendance" on public.driver_attendance;
create policy "update own or admin attendance" on public.driver_attendance for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()))
with check (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()));

drop policy if exists "read own or admin driver duties" on public.driver_duty_sessions;
create policy "read own or admin driver duties" on public.driver_duty_sessions for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()));
drop policy if exists "admin insert driver duties" on public.driver_duty_sessions;
create policy "admin insert driver duties" on public.driver_duty_sessions for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin update driver duties" on public.driver_duty_sessions;
create policy "admin update driver duties" on public.driver_duty_sessions for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin delete driver duties" on public.driver_duty_sessions;
create policy "admin delete driver duties" on public.driver_duty_sessions for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "read applicable driver rates" on public.driver_booking_rates;
create policy "read applicable driver rates" on public.driver_booking_rates for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id is null or driver_id=(select auth.uid()));
drop policy if exists "admin insert driver rates" on public.driver_booking_rates;
create policy "admin insert driver rates" on public.driver_booking_rates for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin update driver rates" on public.driver_booking_rates;
create policy "admin update driver rates" on public.driver_booking_rates for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin delete driver rates" on public.driver_booking_rates;
create policy "admin delete driver rates" on public.driver_booking_rates for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "read own or admin driver settlements" on public.driver_settlements;
create policy "read own or admin driver settlements" on public.driver_settlements for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or driver_id=(select auth.uid()));
drop policy if exists "admin insert driver settlements" on public.driver_settlements;
create policy "admin insert driver settlements" on public.driver_settlements for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin update driver settlements" on public.driver_settlements;
create policy "admin update driver settlements" on public.driver_settlements for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin delete driver settlements" on public.driver_settlements;
create policy "admin delete driver settlements" on public.driver_settlements for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "admin read driver locations" on public.driver_location_updates;
create policy "admin read driver locations" on public.driver_location_updates for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');

drop policy if exists "read own or admin fuel logs" on public.fuel_logs;
create policy "read own or admin fuel logs" on public.fuel_logs for select to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid()))));
drop policy if exists "insert own or admin fuel logs" on public.fuel_logs;
create policy "insert own or admin fuel logs" on public.fuel_logs for insert to authenticated
with check (((select auth.jwt())->'app_metadata'->>'role')='admin' or
  (driver_id=(select auth.uid()) and exists(select 1 from public.bookings b where b.id=booking_id and b.assigned_driver_id=(select auth.uid()))));
drop policy if exists "admin update fuel logs" on public.fuel_logs;
create policy "admin update fuel logs" on public.fuel_logs for update to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "admin delete fuel logs" on public.fuel_logs;
create policy "admin delete fuel logs" on public.fuel_logs for delete to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin');
-- Explicitly remove anonymous RPC execution. The settlement-leg writer is an internal
-- SECURITY DEFINER helper and is not directly callable by application users.
revoke all on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) from public,anon;
grant execute on function public.admin_complete_partner_booking(uuid,numeric,numeric,numeric,text,text,uuid,numeric) to authenticated;
revoke all on function public.admin_record_booking_settlement_leg(uuid,uuid,text,text,numeric,text) from public,anon,authenticated;
revoke all on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) from public,anon;
grant execute on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) to authenticated;
revoke all on function public.create_booking_v2(jsonb) from public,anon;
grant execute on function public.create_booking_v2(jsonb) to authenticated;
revoke all on function public.partner_create_booking(jsonb) from public,anon;
grant execute on function public.partner_create_booking(jsonb) to authenticated;
revoke all on function public.partner_submit_payment(numeric,text,text,uuid) from public,anon;
grant execute on function public.partner_submit_payment(numeric,text,text,uuid) to authenticated;
revoke all on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) from public,anon;
grant execute on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) to authenticated;

-- Keep the auth function call itself inside the scalar subquery so PostgreSQL can
-- evaluate it once per statement rather than once for every expense/fuel row.
drop policy if exists "insert admin or own driver expenses" on public.expenses;
create policy "insert admin or own driver expenses" on public.expenses
for insert to authenticated with check (
  (((select auth.jwt())->'app_metadata'->>'role')='admin')
  or (driver_id=(select auth.uid()) and (
    booking_id is null or exists(select 1 from public.bookings b
      where b.id=expenses.booking_id and b.assigned_driver_id=(select auth.uid()))
  ))
);
drop policy if exists "read admin or own driver expenses" on public.expenses;
create policy "read admin or own driver expenses" on public.expenses
for select to authenticated using (
  (((select auth.jwt())->'app_metadata'->>'role')='admin')
  or (driver_id=(select auth.uid()) and (
    booking_id is null or exists(select 1 from public.bookings b
      where b.id=expenses.booking_id and b.assigned_driver_id=(select auth.uid()))
  ))
);
drop policy if exists "insert admin or own driver fuel logs" on public.fuel_logs;
create policy "insert admin or own driver fuel logs" on public.fuel_logs
for insert to authenticated with check (
  (((select auth.jwt())->'app_metadata'->>'role')='admin')
  or (driver_id=(select auth.uid()) and (
    booking_id is null or exists(select 1 from public.bookings b
      where b.id=fuel_logs.booking_id and b.assigned_driver_id=(select auth.uid()))
  ))
);
drop policy if exists "read admin or own driver fuel logs" on public.fuel_logs;
create policy "read admin or own driver fuel logs" on public.fuel_logs
for select to authenticated using (
  (((select auth.jwt())->'app_metadata'->>'role')='admin')
  or (driver_id=(select auth.uid()) and (
    booking_id is null or exists(select 1 from public.bookings b
      where b.id=fuel_logs.booking_id and b.assigned_driver_id=(select auth.uid()))
  ))
);

-- A single authenticated read policy plus separate Admin write policies avoids
-- multiple permissive SELECT policies on the pricing table.
drop policy if exists "admin manages round trip pricing" on public.round_trip_pricing;
drop policy if exists "authenticated reads round trip pricing" on public.round_trip_pricing;
create policy "authenticated reads round trip pricing" on public.round_trip_pricing
for select to authenticated using (true);
create policy "admin inserts round trip pricing" on public.round_trip_pricing
for insert to authenticated with check ((select private.is_admin()));
create policy "admin updates round trip pricing" on public.round_trip_pricing
for update to authenticated using ((select private.is_admin()))
with check ((select private.is_admin()));
create policy "admin deletes round trip pricing" on public.round_trip_pricing
for delete to authenticated using ((select private.is_admin()));

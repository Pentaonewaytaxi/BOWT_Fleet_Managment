create index if not exists booking_financials_customer_id_idx on public.booking_financials(customer_id);
create index if not exists fuel_logs_reviewed_by_idx on public.fuel_logs(reviewed_by);

drop policy if exists "admin manage booking financials" on public.booking_financials;
drop policy if exists "driver reads assigned booking financials" on public.booking_financials;
drop policy if exists "vendor reads assigned booking financials" on public.booking_financials;
create policy "read booking financials by authorized role" on public.booking_financials
for select to authenticated
using (
  (select private.is_admin())
  or exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and b.assigned_driver_id=(select auth.uid()))
  or vendor_settlement_party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and coalesce(b.assigned_vendor_id,b.vendor_id) in (select v.id from public.vendors v where v.user_id=(select auth.uid())))
);
create policy "admin insert booking financials" on public.booking_financials
for insert to authenticated with check ((select private.is_admin()));
create policy "admin update booking financials" on public.booking_financials
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete booking financials" on public.booking_financials
for delete to authenticated using ((select private.is_admin()));

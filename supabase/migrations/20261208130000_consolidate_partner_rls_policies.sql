create or replace function private.is_admin()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select (select auth.jwt()->'app_metadata'->>'role') = 'admin';
$$;
grant execute on function private.is_admin() to authenticated;

-- Consolidate role-specific read rules into one policy per table/action.
drop policy if exists "read admin or assigned driver bookings" on public.bookings;
drop policy if exists "vendor reads assigned bookings" on public.bookings;
create policy "read bookings by authorized role" on public.bookings
for select to authenticated
using (
  (select private.is_admin())
  or assigned_driver_id = (select auth.uid())
  or coalesce(assigned_vendor_id,vendor_id) in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);

drop policy if exists "admin update bookings" on public.bookings;
drop policy if exists "vendor updates assigned bookings" on public.bookings;
create policy "update bookings by admin or assigned vendor" on public.bookings
for update to authenticated
using (
  (select private.is_admin())
  or coalesce(assigned_vendor_id,vendor_id) in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
)
with check (
  (select private.is_admin())
  or coalesce(assigned_vendor_id,vendor_id) in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);

drop policy if exists "profile read self or admin" on public.profiles;
drop policy if exists "vendor reads own driver profiles" on public.profiles;
create policy "read profiles by owner admin or vendor" on public.profiles
for select to authenticated
using (
  user_id=(select auth.uid())
  or (select private.is_admin())
  or vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);

drop policy if exists "admin manage vehicles" on public.vehicles;
drop policy if exists "vendor reads own vehicles" on public.vehicles;
drop policy if exists "vendor registers own vehicles" on public.vehicles;
drop policy if exists "driver reads only assigned vendor vehicles" on public.vehicles;
create policy "read vehicles by authorized role" on public.vehicles
for select to authenticated
using (
  (select private.is_admin())
  or vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or exists(select 1 from public.bookings b where b.assigned_driver_id=(select auth.uid()) and b.assigned_vendor_vehicle_id=vehicles.id)
);
create policy "insert vehicles by admin or vendor" on public.vehicles
for insert to authenticated
with check (
  (select private.is_admin())
  or (
    vendor_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
    and approval_status='pending' and is_active=false
  )
);
create policy "admin update vehicles" on public.vehicles
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete vehicles" on public.vehicles
for delete to authenticated using ((select private.is_admin()));

drop policy if exists "admin manage vendors" on public.vendors;
drop policy if exists "vendor reads own vendor profile" on public.vendors;
create policy "read vendors by admin or owner" on public.vendors
for select to authenticated using ((select private.is_admin()) or user_id=(select auth.uid()));
create policy "admin insert vendors" on public.vendors
for insert to authenticated with check ((select private.is_admin()));
create policy "admin update vendors" on public.vendors
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete vendors" on public.vendors
for delete to authenticated using ((select private.is_admin()));

drop policy if exists "admin manage partner documents" on public.partner_documents;
drop policy if exists "partners read own documents" on public.partner_documents;
drop policy if exists "partners upload own documents" on public.partner_documents;
create policy "read partner documents by owner or admin" on public.partner_documents
for select to authenticated
using (owner_user_id=(select auth.uid()) or (select private.is_admin()));
create policy "upload partner documents by owner or admin" on public.partner_documents
for insert to authenticated
with check (owner_user_id=(select auth.uid()) or (select private.is_admin()));
create policy "admin update partner documents" on public.partner_documents
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete partner documents" on public.partner_documents
for delete to authenticated using ((select private.is_admin()));

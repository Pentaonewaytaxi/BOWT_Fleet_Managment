drop policy if exists "admin delete driver settlements" on public.driver_settlements;
drop policy if exists "admin insert driver settlements" on public.driver_settlements;
drop policy if exists "admin update driver settlements" on public.driver_settlements;
drop policy if exists "admin manage driver settlements" on public.driver_settlements;
drop policy if exists "driver read own settlements" on public.driver_settlements;
drop policy if exists "read own or admin driver settlements" on public.driver_settlements;
create policy "read driver settlements by admin or owner" on public.driver_settlements
for select to authenticated
using ((select private.is_admin()) or driver_id=(select auth.uid()));
create policy "admin insert driver settlements" on public.driver_settlements
for insert to authenticated
with check ((select private.is_admin()));
create policy "admin update driver settlements" on public.driver_settlements
for update to authenticated
using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete driver settlements" on public.driver_settlements
for delete to authenticated
using ((select private.is_admin()));

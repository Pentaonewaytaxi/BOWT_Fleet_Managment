create or replace function public.driver_update_booking_status(p_booking_id uuid, p_status text)
returns void
language sql
security invoker
set search_path = ''
as $$
  select private.driver_update_booking_status(p_booking_id, p_status);
$$;
revoke all on function public.driver_update_booking_status(uuid,text) from public, anon;
grant execute on function public.driver_update_booking_status(uuid,text) to authenticated;
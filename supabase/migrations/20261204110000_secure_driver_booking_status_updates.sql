
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

drop policy if exists "driver update assigned booking status" on public.bookings;

create or replace function private.driver_update_booking_status(p_booking_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_current text;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  if p_status not in ('accepted','arrived','started','completed') then
    raise exception 'Invalid driver booking status';
  end if;

  select status into v_current
  from public.bookings
  where id = p_booking_id
    and assigned_driver_id = v_uid
  for update;

  if not found then
    raise exception 'Booking is not assigned to this driver';
  end if;

  if not (
    (v_current = 'assigned' and p_status = 'accepted') or
    (v_current = 'accepted' and p_status = 'arrived') or
    (v_current = 'arrived' and p_status = 'started') or
    (v_current = 'started' and p_status = 'completed')
  ) then
    raise exception 'Invalid status transition';
  end if;

  update public.bookings
  set status = p_status
  where id = p_booking_id;
end;
$$;

revoke all on function private.driver_update_booking_status(uuid,text) from public, anon;
grant execute on function private.driver_update_booking_status(uuid,text) to authenticated;

create or replace function public.set_booking_assigned_status()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.assigned_driver_id is not null then
    if tg_op = 'INSERT' and new.status = 'booked' then
      new.status := 'assigned';
    elsif tg_op = 'UPDATE'
      and old.assigned_driver_id is distinct from new.assigned_driver_id
      and new.status = 'booked' then
      new.status := 'assigned';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists bookings_set_assigned_status on public.bookings;
create trigger bookings_set_assigned_status
before insert or update of assigned_driver_id on public.bookings
for each row execute function public.set_booking_assigned_status();
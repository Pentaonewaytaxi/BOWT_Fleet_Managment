create or replace function private.backfill_driver_rate_for_assigned_bookings()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.is_active then
    update public.bookings b
    set driver_rate_id=new.id,
        driver_rate_amount=new.rate_amount
    where b.assigned_driver_id=new.driver_id
      and b.driver_rate_id is null
      and b.service_type=new.service_type
      and lower(trim(coalesce(b.pickup_city,'')))=lower(trim(new.from_city))
      and lower(trim(coalesce(b.drop_city,'')))=lower(trim(new.to_city))
      and (b.pickup_at at time zone 'Asia/Kolkata')::date >= new.effective_from
      and (new.effective_to is null or (b.pickup_at at time zone 'Asia/Kolkata')::date <= new.effective_to)
      and exists(select 1 from public.profiles p where p.user_id=b.assigned_driver_id and p.role='driver' and p.pay_basis='booking');
  end if;
  return new;
end;
$function$;

drop trigger if exists driver_booking_rates_backfill_assigned_bookings on public.driver_booking_rates;
create trigger driver_booking_rates_backfill_assigned_bookings
after insert on public.driver_booking_rates
for each row execute function private.backfill_driver_rate_for_assigned_bookings();

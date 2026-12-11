-- Persist the inputs and server-calculated estimate for every return-trip booking.
alter table public.bookings
  add column if not exists trip_days numeric(8,2),
  add column if not exists estimated_trip_km numeric(10,2),
  add column if not exists night_count integer not null default 0,
  add column if not exists round_trip_vehicle_type text,
  add column if not exists round_trip_estimate numeric(12,2) not null default 0;
alter table public.bookings drop constraint if exists bookings_trip_days_check;
alter table public.bookings add constraint bookings_trip_days_check
  check (trip_days is null or trip_days>0);
alter table public.bookings drop constraint if exists bookings_estimated_trip_km_check;
alter table public.bookings add constraint bookings_estimated_trip_km_check
  check (estimated_trip_km is null or estimated_trip_km>=0);
alter table public.bookings drop constraint if exists bookings_night_count_check;
alter table public.bookings add constraint bookings_night_count_check check (night_count>=0);
alter table public.bookings drop constraint if exists bookings_round_trip_estimate_check;
alter table public.bookings add constraint bookings_round_trip_estimate_check check (round_trip_estimate>=0);

create or replace function private.calculate_round_trip_estimate(
  p_vehicle_type text,p_trip_days numeric,p_trip_km numeric,p_night_count integer,p_pickup_date date
) returns numeric
language plpgsql stable security definer set search_path = ''
as $$
declare v_rate public.round_trip_pricing%rowtype; v_billable_km numeric;
begin
  if p_trip_days is null or p_trip_days<=0 then raise exception 'Return Trip Days must be greater than zero.'; end if;
  if p_trip_km is null or p_trip_km<0 then raise exception 'Estimated Trip KM cannot be negative.'; end if;
  if coalesce(p_night_count,0)<0 then raise exception 'Night Count cannot be negative.'; end if;
  select * into v_rate from public.round_trip_pricing
  where vehicle_type=p_vehicle_type and is_active and effective_from<=coalesce(p_pickup_date,current_date)
    and (effective_to is null or effective_to>=coalesce(p_pickup_date,current_date))
  order by effective_from desc limit 1;
  if not found then raise exception 'No active Round Trip rate is configured for vehicle class %.',p_vehicle_type; end if;
  v_billable_km:=greatest(coalesce(p_trip_km,0),v_rate.minimum_km_per_day*p_trip_days);
  return round(v_billable_km*v_rate.rate_per_km + v_rate.driver_food_per_day*p_trip_days
    + v_rate.night_allowance*coalesce(p_night_count,0),2);
end;
$$;


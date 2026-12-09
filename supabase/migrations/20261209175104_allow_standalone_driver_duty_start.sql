create or replace function private.driver_start_duty(
  p_booking_id uuid default null,
  p_is_outstation boolean default false
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_pay_basis text;
  v_rate numeric(12,2);
  v_session_id uuid;
  v_booking_status text;
begin
  if v_uid is null or ((select auth.jwt())->'app_metadata'->>'role') <> 'driver' then
    raise exception 'Driver login required';
  end if;

  if p_booking_id is not null then
    select b.status into v_booking_status
    from public.bookings b
    where b.id=p_booking_id and b.assigned_driver_id=v_uid;
    if v_booking_status is null then
      raise exception 'આ બુકિંગ તમને સોંપાયેલું નથી.';
    end if;
    if v_booking_status not in ('accepted','arrived','started') then
      raise exception 'Duty Start પહેલાં બુકિંગ Accept કરો.';
    end if;
  end if;

  if exists(select 1 from public.driver_duty_sessions d where d.driver_id=v_uid and d.duty_ended_at is null) then
    raise exception 'તમારી એક Duty પહેલેથી ચાલુ છે. પહેલાં Duty End કરો.';
  end if;

  select p.pay_basis,p.daily_allowance into v_pay_basis,v_rate
  from public.profiles p where p.user_id=v_uid;
  if p_is_outstation and v_pay_basis <> 'fixed_salary' then
    raise exception 'Outstation Bhatthu ફક્ત Fixed Salary Driver માટે છે.';
  end if;

  insert into public.driver_duty_sessions(
    driver_id,start_booking_id,duty_started_at,is_outstation,
    allowance_rate,allowance_units,allowance_amount,created_by
  ) values (
    v_uid,p_booking_id,now(),p_is_outstation,
    case when p_is_outstation then coalesce(v_rate,300) else 0 end,0,0,v_uid
  ) returning id into v_session_id;

  insert into public.driver_attendance(driver_id,attendance_date,status,check_in_at,recorded_by)
  values(v_uid,(now() at time zone 'Asia/Kolkata')::date,'present',now(),v_uid)
  on conflict(driver_id,attendance_date) do update
    set status='present',
        check_in_at=least(coalesce(public.driver_attendance.check_in_at,excluded.check_in_at),excluded.check_in_at),
        updated_at=now();

  return jsonb_build_object('session_id',v_session_id,'duty_started_at',now(),'start_booking_id',p_booking_id);
end;
$function$;

create or replace function public.driver_start_duty(
  p_booking_id uuid default null,
  p_is_outstation boolean default false
) returns jsonb
language sql
set search_path = ''
as $function$
  select private.driver_start_duty(p_booking_id,p_is_outstation);
$function$;

revoke all on function public.driver_start_duty(uuid,boolean) from public, anon;
grant execute on function public.driver_start_duty(uuid,boolean) to authenticated;

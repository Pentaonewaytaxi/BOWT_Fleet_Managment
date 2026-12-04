alter table public.bookings
  add column if not exists driver_rate_id uuid references public.driver_booking_rates(id),
  add column if not exists driver_rate_amount numeric(12,2) check (driver_rate_amount is null or driver_rate_amount >= 0);

create or replace function private.snapshot_booking_driver_rate()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_pay_basis text;
begin
  if new.assigned_driver_id is null then new.driver_rate_id:=null; new.driver_rate_amount:=null; return new; end if;
  select p.pay_basis into v_pay_basis from public.profiles p where p.user_id=new.assigned_driver_id and p.role='driver';
  if v_pay_basis='booking' then
    select r.id,r.rate_amount into new.driver_rate_id,new.driver_rate_amount
    from public.driver_booking_rates r
    where r.driver_id=new.assigned_driver_id and r.is_active=true and r.service_type=new.service_type
      and lower(trim(r.from_city))=lower(trim(coalesce(new.pickup_city,'')))
      and lower(trim(r.to_city))=lower(trim(coalesce(new.drop_city,'')))
      and r.effective_from <= (new.pickup_at at time zone 'Asia/Kolkata')::date
      and (r.effective_to is null or r.effective_to >= (new.pickup_at at time zone 'Asia/Kolkata')::date)
    order by r.effective_from desc,r.created_at desc limit 1;
  else new.driver_rate_id:=null; new.driver_rate_amount:=null; end if;
  return new;
end; $$;

drop trigger if exists bookings_snapshot_driver_rate on public.bookings;
create trigger bookings_snapshot_driver_rate before insert on public.bookings
for each row execute function private.snapshot_booking_driver_rate();

create unique index if not exists driver_settlements_one_booking_pay
on public.driver_settlements(booking_id)
where booking_id is not null and settlement_type='booking_pay';

create or replace function private.create_driver_booking_settlement()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if new.status='completed' and old.status is distinct from 'completed'
     and new.assigned_driver_id is not null and coalesce(new.driver_rate_amount,0)>0 then
    insert into public.driver_settlements(driver_id,booking_id,settlement_type,amount,direction,payment_status,reference_note)
    values(new.assigned_driver_id,new.id,'booking_pay',new.driver_rate_amount,'payable_to_driver','pending','Automatic route-wise booking rate')
    on conflict (booking_id) where booking_id is not null and settlement_type='booking_pay' do nothing;
  end if;
  return new;
end; $$;

drop trigger if exists bookings_create_driver_booking_settlement on public.bookings;
create trigger bookings_create_driver_booking_settlement after update of status on public.bookings
for each row execute function private.create_driver_booking_settlement();

drop policy if exists "admin manage driver settlements" on public.driver_settlements;
create policy "admin manage driver settlements" on public.driver_settlements for all to authenticated
using (((select auth.jwt())->'app_metadata'->>'role')='admin')
with check (((select auth.jwt())->'app_metadata'->>'role')='admin');
drop policy if exists "driver read own settlements" on public.driver_settlements;
create policy "driver read own settlements" on public.driver_settlements for select to authenticated
using ((((select auth.jwt())->'app_metadata'->>'role')='admin') or driver_id=(select auth.uid()));

create or replace function private.driver_start_duty(p_booking_id uuid,p_is_outstation boolean default false)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_pay_basis text; v_rate numeric(12,2); v_session_id uuid; v_status text;
begin
  if v_uid is null or ((select auth.jwt())->'app_metadata'->>'role')<>'driver' then raise exception 'Driver login required'; end if;
  select b.status into v_status from public.bookings b where b.id=p_booking_id and b.assigned_driver_id=v_uid;
  if v_status is null then raise exception 'આ બુકિંગ તમને સોંપાયેલું નથી.'; end if;
  if v_status not in ('accepted','arrived','started') then raise exception 'Duty Start પહેલાં બુકિંગ Accept કરો.'; end if;
  if exists(select 1 from public.driver_duty_sessions d where d.driver_id=v_uid and d.duty_ended_at is null) then raise exception 'તમારી એક Duty પહેલેથી ચાલુ છે. પહેલાં Duty End કરો.'; end if;
  select p.pay_basis,p.daily_allowance into v_pay_basis,v_rate from public.profiles p where p.user_id=v_uid;
  if p_is_outstation and v_pay_basis<>'fixed_salary' then raise exception 'Outstation Bhatthu ફક્ત Fixed Salary Driver માટે છે.'; end if;
  insert into public.driver_duty_sessions(driver_id,start_booking_id,duty_started_at,is_outstation,allowance_rate,allowance_units,allowance_amount,created_by)
  values(v_uid,p_booking_id,now(),p_is_outstation,case when p_is_outstation then coalesce(v_rate,300) else 0 end,0,0,v_uid)
  returning id into v_session_id;
  insert into public.driver_attendance(driver_id,attendance_date,status,check_in_at,recorded_by)
  values(v_uid,(now() at time zone 'Asia/Kolkata')::date,'present',now(),v_uid)
  on conflict(driver_id,attendance_date) do update set status='present',check_in_at=least(coalesce(public.driver_attendance.check_in_at,excluded.check_in_at),excluded.check_in_at),updated_at=now();
  return jsonb_build_object('session_id',v_session_id,'duty_started_at',now());
end; $$;

create or replace function private.driver_end_duty()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_duty public.driver_duty_sessions%rowtype; v_end timestamptz:=now(); v_hours numeric; v_units numeric; v_amount numeric; v_day date;
begin
  if v_uid is null or ((select auth.jwt())->'app_metadata'->>'role')<>'driver' then raise exception 'Driver login required'; end if;
  select * into v_duty from public.driver_duty_sessions d where d.driver_id=v_uid and d.duty_ended_at is null order by d.duty_started_at desc limit 1 for update;
  if v_duty.id is null then raise exception 'કોઈ ચાલુ Duty મળી નથી.'; end if;
  v_hours:=extract(epoch from (v_end-v_duty.duty_started_at))/3600;
  v_units:=case when v_duty.is_outstation then greatest(1,ceil(v_hours/24)) else 0 end;
  v_amount:=v_units*v_duty.allowance_rate;
  update public.driver_duty_sessions set duty_ended_at=v_end,allowance_units=v_units,allowance_amount=v_amount where id=v_duty.id;
  if v_amount>0 then
    insert into public.driver_settlements(driver_id,booking_id,settlement_type,amount,direction,payment_status,reference_note)
    values(v_uid,v_duty.start_booking_id,'allowance',v_amount,'payable_to_driver','pending','Automatic 24-hour outstation allowance');
  end if;
  for v_day in select generate_series((v_duty.duty_started_at at time zone 'Asia/Kolkata')::date,(v_end at time zone 'Asia/Kolkata')::date,interval '1 day')::date loop
    insert into public.driver_attendance(driver_id,attendance_date,status,check_in_at,check_out_at,recorded_by)
    values(v_uid,v_day,'present',
      case when v_day=(v_duty.duty_started_at at time zone 'Asia/Kolkata')::date then v_duty.duty_started_at else (v_day::timestamp at time zone 'Asia/Kolkata') end,
      case when v_day=(v_end at time zone 'Asia/Kolkata')::date then v_end else ((v_day+1)::timestamp at time zone 'Asia/Kolkata')-interval '1 second' end,v_uid)
    on conflict(driver_id,attendance_date) do update set status='present',
      check_in_at=coalesce(public.driver_attendance.check_in_at,excluded.check_in_at),
      check_out_at=greatest(coalesce(public.driver_attendance.check_out_at,excluded.check_out_at),excluded.check_out_at),updated_at=now();
  end loop;
  return jsonb_build_object('session_id',v_duty.id,'duty_ended_at',v_end,'allowance_units',v_units,'allowance_amount',v_amount);
end; $$;

create or replace function public.driver_start_duty(p_booking_id uuid,p_is_outstation boolean default false)
returns jsonb language sql security invoker set search_path='' as $$ select private.driver_start_duty(p_booking_id,p_is_outstation); $$;
create or replace function public.driver_end_duty()
returns jsonb language sql security invoker set search_path='' as $$ select private.driver_end_duty(); $$;
revoke all on function private.driver_start_duty(uuid,boolean) from public,anon;
revoke all on function private.driver_end_duty() from public,anon;
grant usage on schema private to authenticated;
grant execute on function private.driver_start_duty(uuid,boolean) to authenticated;
grant execute on function private.driver_end_duty() to authenticated;
revoke all on function public.driver_start_duty(uuid,boolean) from public,anon;
revoke all on function public.driver_end_duty() from public,anon;
grant execute on function public.driver_start_duty(uuid,boolean) to authenticated;
grant execute on function public.driver_end_duty() to authenticated;

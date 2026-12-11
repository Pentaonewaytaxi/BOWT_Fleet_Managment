-- Authenticated, role-checked write paths for party adjustments and booking settlement legs.
create or replace function public.record_party_adjustment(
  p_party_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_direction text,
  p_description text,
  p_booking_id uuid default null,
  p_reference text default null,
  p_entry_date date default current_date
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid(); v_is_admin boolean; v_party public.vendors%rowtype;
  v_account uuid; v_id uuid; v_number text; v_debit numeric:=0; v_credit numeric:=0;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Adjustment amount must be greater than zero.'; end if;
  if p_adjustment_type not in ('debit_note','credit_note','adjustment') then raise exception 'Invalid adjustment type.'; end if;
  if p_direction not in ('debit_party','credit_party') then raise exception 'Invalid adjustment direction.'; end if;
  if nullif(btrim(p_description),'') is null then raise exception 'Description is required.'; end if;
  v_is_admin:=private.is_admin();
  select * into v_party from public.vendors where id=p_party_id;
  if not found then raise exception 'Party not found.'; end if;
  if not v_is_admin and (v_party.user_id is distinct from v_uid or not v_party.is_active or v_party.verification_status<>'approved') then
    raise exception 'You may create notes only for your own approved active party account.';
  end if;
  if p_booking_id is not null and not exists(select 1 from public.bookings where id=p_booking_id) then
    raise exception 'Booking not found.';
  end if;
  if p_booking_id is not null and not v_is_admin and not exists(
    select 1 from public.bookings where id=p_booking_id and (vendor_id=p_party_id or assigned_vendor_id=p_party_id)
  ) then raise exception 'You may attach a note only to a booking linked to your party.'; end if;
  v_number:='BOWT-'||case p_adjustment_type when 'debit_note' then 'DN' when 'credit_note' then 'CN' else 'ADJ' end
    ||'-'||to_char(coalesce(p_entry_date,current_date),'YYYYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  insert into public.party_adjustments(party_id,adjustment_type,amount,direction,booking_id,note_number,description,reference,entry_date,recorded_by)
  values(p_party_id,p_adjustment_type,p_amount,p_direction,p_booking_id,v_number,btrim(p_description),nullif(btrim(p_reference),''),coalesce(p_entry_date,current_date),v_uid)
  returning id into v_id;
  v_account:=private.ensure_ledger_account('vendor',p_party_id,v_party.name,v_party.mobile);
  if p_direction='debit_party' then v_debit:=p_amount; else v_credit:=p_amount; end if;
  perform private.post_ledger_line(v_account,p_booking_id,v_number||' · '||btrim(p_description),v_debit,v_credit,'posted',v_uid,'adjustment:'||v_id);
  return v_id;
end;
$$;

create or replace function public.admin_record_booking_settlement_leg(
  p_booking_id uuid,
  p_party_id uuid,
  p_party_role text,
  p_direction text,
  p_amount numeric,
  p_description text
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid(); v_party public.vendors%rowtype; v_leg uuid;
  v_account uuid; v_status text; v_debit numeric:=0; v_credit numeric:=0;
begin
  if v_uid is null or not private.is_admin() then raise exception 'Admin access required.'; end if;
  if p_party_role not in ('vendor','supplier') then raise exception 'Party role must be Vendor or Supplier.'; end if;
  if p_direction not in ('payable_to_party','receivable_from_party') then raise exception 'Invalid settlement direction.'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Settlement amount must be greater than zero.'; end if;
  if nullif(btrim(p_description),'') is null then raise exception 'Settlement description is required.'; end if;
  if not exists(select 1 from public.bookings where id=p_booking_id) then raise exception 'Booking not found.'; end if;
  select * into v_party from public.vendors where id=p_party_id;
  if not found then raise exception 'Party not found.'; end if;
  if not v_party.is_active or v_party.verification_status<>'approved' then raise exception 'Settlement party must be active and approved.'; end if;
  if not (p_party_role=any(v_party.party_roles)) then raise exception 'Party is not registered for the selected role.'; end if;
  select case when status='completed' then 'posted' else 'pending' end into v_status from public.bookings where id=p_booking_id;
  insert into public.booking_settlement_legs(booking_id,party_id,party_role,direction,amount,description,status,created_by,source_key)
  values(p_booking_id,p_party_id,p_party_role,p_direction,p_amount,btrim(p_description),v_status,v_uid,
    'booking-settlement:'||p_booking_id||':'||p_party_role||':'||gen_random_uuid())
  returning id into v_leg;
  v_account:=private.ensure_ledger_account('vendor',p_party_id,v_party.name,v_party.mobile);
  if p_direction='payable_to_party' then v_credit:=p_amount; else v_debit:=p_amount; end if;
  perform private.post_ledger_line(v_account,p_booking_id,btrim(p_description),v_debit,v_credit,v_status,v_uid,'settlement-leg:'||v_leg);
  return v_leg;
end;
$$;

-- Partner-submitted remittances are recorded as received by BOWT; partners cannot pay themselves
-- or post an outgoing company payment from their own portal.
create or replace function public.partner_submit_payment(
  p_amount numeric,
  p_mode text,
  p_reference text default null,
  p_booking_id uuid default null
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid(); v_party public.vendors%rowtype; v_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if coalesce(auth.jwt()->'app_metadata'->>'role','') not in ('vendor','supplier') then
    raise exception 'Vendor or Supplier login required.';
  end if;
  if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be greater than zero.'; end if;
  if p_mode not in ('cash','online','bank_transfer','other') then raise exception 'Invalid payment mode.'; end if;
  select * into v_party from public.vendors where user_id=v_uid and is_active and verification_status='approved';
  if not found then raise exception 'Approved party account not found.'; end if;
  if p_booking_id is not null and not exists(select 1 from public.bookings where id=p_booking_id and
      (vendor_id=v_party.id or assigned_vendor_id=v_party.id)) then
    raise exception 'Booking is not linked to your party account.';
  end if;
  insert into public.payments(booking_id,party_type,party_id,direction,mode,amount,status,reference_note,recorded_by,collected_by)
  values(p_booking_id,'vendor',v_party.id,'received_by_us',p_mode,p_amount,'pending',
    nullif(btrim(p_reference),''),v_uid,'other') returning id into v_id;
  update public.payments set status='received',verified_by=v_uid,verified_at=now() where id=v_id;
  return v_id;
end;
$$;

revoke all on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) from public;
revoke all on function public.admin_record_booking_settlement_leg(uuid,uuid,text,text,numeric,text) from public;
revoke all on function public.partner_submit_payment(numeric,text,text,uuid) from public;
grant execute on function public.record_party_adjustment(uuid,text,numeric,text,text,uuid,text,date) to authenticated;
grant execute on function public.admin_record_booking_settlement_leg(uuid,uuid,text,text,numeric,text) to authenticated;
grant execute on function public.partner_submit_payment(numeric,text,text,uuid) to authenticated;

create or replace function public.admin_save_round_trip_pricing(
  p_vehicle_type text,
  p_minimum_km_per_day numeric,
  p_rate_per_km numeric,
  p_driver_food_per_day numeric,
  p_night_allowance numeric,
  p_toll_extra boolean default true,
  p_parking_extra boolean default true,
  p_permit_extra boolean default true,
  p_effective_from date default current_date
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_type text:=nullif(btrim(p_vehicle_type),'');
begin
  if auth.uid() is null or not private.is_admin() then raise exception 'Admin access required.'; end if;
  if v_type is null then raise exception 'Vehicle type is required.'; end if;
  if p_minimum_km_per_day<=0 or p_rate_per_km<0 or p_driver_food_per_day<0 or p_night_allowance<0 then
    raise exception 'Pricing values must be non-negative and minimum KM must be greater than zero.';
  end if;
  update public.round_trip_pricing set is_active=false,
    effective_to=least(coalesce(effective_to,p_effective_from-1),p_effective_from-1)
  where vehicle_type=v_type and is_active and effective_from<p_effective_from;
  insert into public.round_trip_pricing(vehicle_type,minimum_km_per_day,rate_per_km,driver_food_per_day,
    night_allowance,toll_extra,parking_extra,permit_extra,effective_from,is_active,created_by)
  values(v_type,p_minimum_km_per_day,p_rate_per_km,p_driver_food_per_day,p_night_allowance,
    coalesce(p_toll_extra,true),coalesce(p_parking_extra,true),coalesce(p_permit_extra,true),
    coalesce(p_effective_from,current_date),true,auth.uid())
  on conflict(vehicle_type,effective_from) do update set
    minimum_km_per_day=excluded.minimum_km_per_day,rate_per_km=excluded.rate_per_km,
    driver_food_per_day=excluded.driver_food_per_day,night_allowance=excluded.night_allowance,
    toll_extra=excluded.toll_extra,parking_extra=excluded.parking_extra,permit_extra=excluded.permit_extra,
    is_active=true,created_by=excluded.created_by
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) from public;
grant execute on function public.admin_save_round_trip_pricing(text,numeric,numeric,numeric,numeric,boolean,boolean,boolean,date) to authenticated;

-- Only Admin may inspect all notes and settlement legs. Partners can see their own posted ledger
-- and submit remittances through the guarded RPC above.
drop policy if exists "admin reads booking settlement legs" on public.booking_settlement_legs;
create policy "admin or party reads booking settlement legs" on public.booking_settlement_legs
for select to authenticated using (
  (select private.is_admin()) or party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);
drop policy if exists "admin reads party adjustments" on public.party_adjustments;
create policy "admin or party reads party adjustments" on public.party_adjustments
for select to authenticated using (
  (select private.is_admin()) or party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
);

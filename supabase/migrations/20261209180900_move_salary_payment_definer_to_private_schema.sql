CREATE OR REPLACE FUNCTION public.admin_record_driver_salary_payment(p_driver_id uuid, p_period_start date, p_period_end date, p_amount numeric, p_mode text, p_reference_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select private.admin_record_driver_salary_payment(p_driver_id,p_period_start,p_period_end,p_amount,p_mode,p_reference_note);
$function$
;

CREATE OR REPLACE FUNCTION private.admin_record_driver_salary_payment(p_driver_id uuid, p_period_start date, p_period_end date, p_amount numeric, p_mode text, p_reference_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_settlement_id uuid;
  v_payment_id uuid;
begin
  if v_uid is null or (select auth.jwt()->'app_metadata'->>'role') <> 'admin' then
    raise exception 'Only Admin can record salary payments.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Salary amount must be greater than zero.';
  end if;
  if p_period_start is null or p_period_end is null or p_period_start > p_period_end then
    raise exception 'Select a valid salary period.';
  end if;
  if p_mode not in ('cash','online','bank_transfer','other') then
    raise exception 'Invalid salary payment mode.';
  end if;
  if not exists (
    select 1 from public.profiles
    where user_id=p_driver_id and role='driver' and is_active=true and pay_basis='fixed_salary'
  ) then
    raise exception 'Choose an active Fixed Salary Driver.';
  end if;

  insert into public.driver_settlements(
    driver_id,settlement_type,period_start,period_end,amount,direction,
    payment_status,reference_note,recorded_by
  ) values (
    p_driver_id,'salary',p_period_start,p_period_end,p_amount,'payable_to_driver',
    'pending',nullif(trim(p_reference_note),''),v_uid
  ) returning id into v_settlement_id;

  insert into public.payments(
    booking_id,party_type,party_id,direction,mode,amount,status,
    reference_note,recorded_by,collected_by
  ) values (
    null,'driver',p_driver_id,'paid_by_us',p_mode,p_amount,'pending',
    coalesce(nullif(trim(p_reference_note),''),'Fixed salary payment'),v_uid,'admin'
  ) returning id into v_payment_id;

  update public.payments
  set status='paid',verified_by=v_uid,verified_at=now()
  where id=v_payment_id;

  update public.driver_settlements
  set payment_status='paid',payment_mode=p_mode,paid_at=now()
  where id=v_settlement_id;

  return jsonb_build_object('success',true,'settlement_id',v_settlement_id,'payment_id',v_payment_id);
end;
$function$
;
revoke all on function public.admin_record_driver_salary_payment(uuid,date,date,numeric,text,text) from public, anon;
grant execute on function public.admin_record_driver_salary_payment(uuid,date,date,numeric,text,text) to authenticated;
revoke all on function private.admin_record_driver_salary_payment(uuid,date,date,numeric,text,text) from public, anon;
grant execute on function private.admin_record_driver_salary_payment(uuid,date,date,numeric,text,text) to authenticated;

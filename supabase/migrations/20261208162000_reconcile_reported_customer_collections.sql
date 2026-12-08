create or replace function private.apply_verified_customer_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fin public.booking_financials%rowtype;
  v_total numeric;
  v_reported numeric;
begin
  if new.direction='received_by_us' and new.party_type='customer' and new.booking_id is not null then
    select * into v_fin from public.booking_financials where booking_id=new.booking_id for update;
    if v_fin.booking_id is not null then
      if new.status='received' and old.status is distinct from 'received' then
        v_total:=v_fin.customer_amount_collected+new.amount;
        v_reported:=greatest(v_fin.customer_amount_reported-new.amount,0);
        if v_fin.customer_fare>0 and v_total>v_fin.customer_fare then
          raise exception 'Verified customer collections cannot exceed the booking fare.';
        end if;
        update public.booking_financials
        set customer_amount_collected=v_total,
            customer_amount_reported=v_reported,
            collection_status=case
              when v_fin.customer_fare>0 and v_total>=v_fin.customer_fare then 'collected'
              when v_total>0 then 'partially_collected'
              when v_reported>0 then 'reported_pending_verification'
              else 'pending' end,
            updated_at=now()
        where booking_id=new.booking_id;
      elsif new.status='failed' and old.status='pending' and new.collected_by='driver' then
        v_reported:=greatest(v_fin.customer_amount_reported-new.amount,0);
        update public.booking_financials
        set customer_amount_reported=v_reported,
            collection_status=case
              when v_fin.customer_amount_collected>0 and v_fin.customer_fare>0 and v_fin.customer_amount_collected>=v_fin.customer_fare then 'collected'
              when v_fin.customer_amount_collected>0 then 'partially_collected'
              when v_reported>0 then 'reported_pending_verification'
              else 'pending' end,
            updated_at=now()
        where booking_id=new.booking_id;
      end if;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.apply_verified_customer_payment() from public,anon,authenticated;

create table if not exists public.booking_financials (
  booking_id uuid primary key references public.bookings(id) on delete cascade,
  customer_id uuid references public.customers(id),
  vendor_settlement_party_id uuid references public.vendors(id),
  owner_agreed_income numeric not null default 0 check (owner_agreed_income >= 0),
  customer_fare numeric not null default 0 check (customer_fare >= 0),
  customer_amount_reported numeric not null default 0 check (customer_amount_reported >= 0),
  customer_amount_collected numeric not null default 0 check (customer_amount_collected >= 0),
  customer_collection_mode text not null default 'cash'
    check (customer_collection_mode in ('cash','online','bank_transfer','other','none')),
  collection_holder text not null default 'driver'
    check (collection_holder in ('driver','admin','vendor','customer_online','other','none')),
  vendor_settlement_direction text not null default 'none'
    check (vendor_settlement_direction in ('none','payable_to_vendor','receivable_from_vendor')),
  vendor_settlement_amount numeric not null default 0 check (vendor_settlement_amount >= 0),
  driver_collection_required boolean not null default false,
  collection_status text not null default 'pending'
    check (collection_status in ('pending','reported_pending_verification','partially_collected','collected','vendor_collected','prepaid','waived','disputed')),
  payment_instruction text not null default '',
  financial_review_status text not null default 'pending'
    check (financial_review_status in ('pending','reviewed','disputed','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists booking_financials_vendor_party_idx on public.booking_financials(vendor_settlement_party_id);
create index if not exists booking_financials_collection_status_idx on public.booking_financials(collection_status);

alter table public.payments
  add column if not exists collected_by text not null default 'admin'
    check (collected_by in ('driver','admin','vendor','customer_online','other','none'));

alter table public.booking_financials enable row level security;
grant select,insert,update,delete on public.booking_financials to authenticated;
create policy "admin manage booking financials" on public.booking_financials
for all to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "driver reads assigned booking financials" on public.booking_financials
for select to authenticated using (
  exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and b.assigned_driver_id=(select auth.uid()))
);
create policy "vendor reads assigned booking financials" on public.booking_financials
for select to authenticated using (
  vendor_settlement_party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))
  or exists(select 1 from public.bookings b where b.id=booking_financials.booking_id and coalesce(b.assigned_vendor_id,b.vendor_id) in (select v.id from public.vendors v where v.user_id=(select auth.uid())))
);

create or replace function private.apply_verified_customer_payment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_fin public.booking_financials%rowtype; v_total numeric;
begin
  if new.status='received' and old.status is distinct from 'received'
     and new.direction='received_by_us' and new.party_type='customer'
     and new.booking_id is not null then
    select * into v_fin from public.booking_financials where booking_id=new.booking_id for update;
    if v_fin.booking_id is not null then
      v_total:=v_fin.customer_amount_collected+new.amount;
      if v_fin.customer_fare>0 and v_total>v_fin.customer_fare then
        raise exception 'Verified customer collections cannot exceed the booking fare.';
      end if;
      update public.booking_financials
      set customer_amount_collected=v_total,
          collection_status=case
            when customer_fare>0 and v_total>=customer_fare then 'collected'
            when v_total>0 then 'partially_collected'
            else collection_status end,
          updated_at=now()
      where booking_id=new.booking_id;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.apply_verified_customer_payment() from public,anon,authenticated;
drop trigger if exists apply_verified_customer_payment on public.payments;
create trigger apply_verified_customer_payment
after update of status on public.payments
for each row execute function private.apply_verified_customer_payment();

create or replace function public.driver_record_customer_collection(
  p_booking_id uuid,
  p_amount numeric,
  p_mode text,
  p_reference_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_fin public.booking_financials%rowtype;
  v_booking public.bookings%rowtype;
  v_payment_id uuid;
  v_reported numeric;
begin
  if v_uid is null or (select auth.jwt()->'app_metadata'->>'role') <> 'driver' then
    raise exception 'Driver login required.';
  end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter a collection amount greater than zero.'; end if;
  if p_mode not in ('cash','online','bank_transfer','other') then raise exception 'Invalid collection mode.'; end if;
  select * into v_booking from public.bookings
  where id=p_booking_id and assigned_driver_id=v_uid for update;
  if v_booking.id is null then raise exception 'This booking is not assigned to you.'; end if;
  if v_booking.status not in ('started','completed') then raise exception 'Customer collection can be entered after the trip starts.'; end if;
  select * into v_fin from public.booking_financials where booking_id=p_booking_id for update;
  if v_fin.booking_id is null then raise exception 'Financial instructions are not available for this booking.'; end if;
  if v_fin.collection_holder<>'driver' or not v_fin.driver_collection_required then
    raise exception 'Do not collect from the customer for this booking. Follow the payment instruction shown in the app.';
  end if;
  v_reported:=v_fin.customer_amount_reported+p_amount;
  if v_fin.customer_fare<=0 or v_reported+v_fin.customer_amount_collected>v_fin.customer_fare then
    raise exception 'Reported collection cannot exceed the customer fare.';
  end if;
  insert into public.payments(booking_id,party_type,party_id,direction,mode,amount,status,reference_note,recorded_by,collected_by)
  values(p_booking_id,'customer',v_booking.customer_id,'received_by_us',p_mode,p_amount,'pending',nullif(trim(p_reference_note),''),v_uid,'driver')
  returning id into v_payment_id;
  update public.booking_financials
  set customer_amount_reported=v_reported,
      collection_status='reported_pending_verification',
      updated_at=now()
  where booking_id=p_booking_id;
  return jsonb_build_object('success',true,'payment_id',v_payment_id,'reported_amount',v_reported,'verified_amount',v_fin.customer_amount_collected,'status','pending_admin_verification');
end;
$$;
revoke all on function public.driver_record_customer_collection(uuid,numeric,text,text) from public,anon;
grant execute on function public.driver_record_customer_collection(uuid,numeric,text,text) to authenticated;

-- Existing bookings retain their original commercial values; unknown customer fares are not guessed.
insert into public.booking_financials(
 booking_id,customer_id,vendor_settlement_party_id,owner_agreed_income,
 customer_fare,customer_collection_mode,collection_holder,
 vendor_settlement_direction,vendor_settlement_amount,driver_collection_required,
 collection_status,payment_instruction
)
select b.id,b.customer_id,coalesce(b.assigned_vendor_id,b.vendor_id),b.estimated_income,
 0,b.payment_mode,b.collection_holder,
 case when b.supplier_payable>0 then 'payable_to_vendor' when b.vendor_receivable>0 then 'receivable_from_vendor' else 'none' end,
 greatest(b.supplier_payable,b.vendor_receivable),
 b.collection_holder='driver' and b.customer_cash_to_collect>0,
 case when b.collection_holder='vendor' then 'vendor_collected' else 'pending' end,
 case when b.collection_holder='vendor' then 'Do not collect from customer. Vendor collects and remits to BOWT.'
      when b.collection_holder='admin' then 'Do not collect from customer. Office/Admin will collect.'
      when b.collection_holder='customer_online' then 'Customer online payment. Do not collect cash.'
      when b.collection_holder='driver' then 'Collect the amount instructed by BOWT and report the actual collection.'
      else 'Follow the payment instruction from BOWT Admin.' end
from public.bookings b
on conflict(booking_id) do nothing;

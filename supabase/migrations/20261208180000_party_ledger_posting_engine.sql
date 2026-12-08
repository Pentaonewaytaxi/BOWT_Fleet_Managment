-- Idempotent party-ledger posting engine. Ledger rows are created from verified business events.
alter table public.ledger_entries add column if not exists source_key text;
create unique index if not exists ledger_entries_source_key_uidx on public.ledger_entries(source_key) where source_key is not null;
create unique index if not exists ledger_accounts_party_uidx on public.ledger_accounts(party_type,party_id) where party_id is not null;
create unique index if not exists ledger_accounts_system_uidx on public.ledger_accounts(party_type,display_name) where party_id is null;
create index if not exists ledger_entries_account_entry_at_idx on public.ledger_entries(account_id,entry_at desc);
create index if not exists ledger_entries_booking_id_idx on public.ledger_entries(booking_id);

alter table public.booking_financials
  add column if not exists commission_payable numeric not null default 0 check (commission_payable>=0);

create or replace function private.ensure_ledger_account(
  p_party_type text,p_party_id uuid,p_display_name text,p_mobile text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if p_party_id is null then
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(p_party_type,null,p_display_name,p_mobile)
    on conflict(party_type,display_name) where party_id is null
    do update set mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  else
    insert into public.ledger_accounts(party_type,party_id,display_name,mobile)
    values(p_party_type,p_party_id,p_display_name,p_mobile)
    on conflict(party_type,party_id) where party_id is not null
    do update set display_name=excluded.display_name,mobile=coalesce(excluded.mobile,public.ledger_accounts.mobile)
    returning id into v_id;
  end if;
  return v_id;
end;
$$;

create or replace function private.post_ledger_line(
  p_account_id uuid,p_booking_id uuid,p_description text,p_debit numeric,p_credit numeric,
  p_status text,p_created_by uuid,p_source_key text,p_reversal_of uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(p_debit,0)=0 and coalesce(p_credit,0)=0 then return; end if;
  if coalesce(p_debit,0)>0 and coalesce(p_credit,0)>0 then raise exception 'A ledger line cannot have both debit and credit.'; end if;
  insert into public.ledger_entries(account_id,booking_id,description,debit,credit,status,created_by,source_key,reversal_of)
  values(p_account_id,p_booking_id,p_description,coalesce(p_debit,0),coalesce(p_credit,0),p_status,p_created_by,p_source_key,p_reversal_of)
  on conflict(source_key) where source_key is not null do nothing;
end;
$$;

create or replace function private.validate_booking_financial_terms()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare v_vendor record; v_commission numeric:=0; v_payable numeric:=0;
begin
  select coalesce(b.commission_payable,0) into v_commission from public.bookings b where b.id=new.booking_id;
  new.commission_payable:=coalesce(v_commission,0);
  if new.driver_collection_required and new.customer_fare<=0 then
    raise exception 'Customer Fare is required when the driver must collect payment.';
  end if;
  if new.customer_amount_reported+new.customer_amount_collected>new.customer_fare and new.customer_fare>0 then
    raise exception 'Reported and verified customer collection cannot exceed the customer fare.';
  end if;
  if new.vendor_settlement_direction<>'none' then
    if new.vendor_settlement_party_id is null or new.vendor_settlement_amount<=0 then
      raise exception 'Vendor settlement requires a registered vendor and a positive amount.';
    end if;
    select v.user_id,v.is_active,v.verification_status into v_vendor
    from public.vendors v where v.id=new.vendor_settlement_party_id;
    if not found or v_vendor.user_id is null or not v_vendor.is_active or v_vendor.verification_status<>'approved' then
      raise exception 'Vendor settlement must be linked to an approved BOWT vendor account.';
    end if;
  end if;
  if new.collection_holder='vendor' then
    if new.vendor_settlement_direction<>'receivable_from_vendor' then
      raise exception 'If the vendor collects from the customer, set Vendor Receivable and the approved vendor account.';
    end if;
    if abs(new.owner_agreed_income-new.vendor_settlement_amount)>0.01 then
      raise exception 'Vendor collection amount must equal the agreed BOWT income.';
    end if;
  else
    v_payable:=case when new.vendor_settlement_direction='payable_to_vendor' then new.vendor_settlement_amount else 0 end;
    if new.customer_fare>0 and abs(new.customer_fare-(new.owner_agreed_income+v_payable+new.commission_payable))>0.01 then
      raise exception 'Customer Fare must equal BOWT agreed income plus vendor payable plus commission payable.';
    end if;
    if new.customer_fare=0 and new.owner_agreed_income+v_payable+new.commission_payable>0 then
      raise exception 'Enter Customer Fare before saving income, vendor payable or commission.';
    end if;
  end if;
  return new;
end;
$$;

create or replace function private.post_booking_financial_terms()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_booking public.bookings%rowtype;
  v_account uuid;
  v_status text;
  v_name text;
  v_mobile text;
begin
  select * into v_booking from public.bookings where id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;
  if exists(select 1 from public.ledger_entries where booking_id=new.booking_id and status='posted' and source_key like 'booking:%') then
    raise exception 'Posted booking financials are locked. Use a separate adjustment entry.';
  end if;
  delete from public.ledger_entries
  where booking_id=new.booking_id and status='pending' and source_key like 'booking:%';
  v_status:=case when v_booking.status='completed' then 'posted' else 'pending' end;

  if new.collection_holder<>'vendor' and new.customer_fare>0 then
    select c.name,c.mobile into v_name,v_mobile from public.customers c where c.id=new.customer_id;
    v_account:=private.ensure_ledger_account('customer',new.customer_id,coalesce(v_name,v_booking.customer_name),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Customer receivable · '||v_booking.booking_code,new.customer_fare,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':customer');
  end if;

  if new.vendor_settlement_direction='payable_to_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor payable · '||v_booking.booking_code,0,new.vendor_settlement_amount,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  elsif new.vendor_settlement_direction='receivable_from_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor receivable · '||v_booking.booking_code,new.vendor_settlement_amount,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  end if;

  if new.commission_payable>0 then
    v_account:=private.ensure_ledger_account('other',null,'Commission Payable',null);
    perform private.post_ledger_line(v_account,new.booking_id,'Commission payable · '||v_booking.booking_code,0,new.commission_payable,v_status,v_booking.created_by,'booking:'||new.booking_id||':commission');
  end if;

  if new.owner_agreed_income>0 then
    v_account:=private.ensure_ledger_account('owner',null,'BOWT Operating Revenue',null);
    perform private.post_ledger_line(v_account,new.booking_id,'BOWT agreed trip income · '||v_booking.booking_code,0,new.owner_agreed_income,v_status,v_booking.created_by,'booking:'||new.booking_id||':revenue');
  end if;
  return new;
end;
$$;

create or replace function private.handle_booking_ledger_lifecycle()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_entry record;
begin
  if new.status='completed' and old.status is distinct from 'completed' then
    update public.ledger_entries set status='posted'
    where booking_id=new.id and status='pending';
  elsif new.status='cancelled' and old.status is distinct from 'cancelled' then
    update public.ledger_entries set status='reversed'
    where booking_id=new.id and status='pending';
    for v_entry in
      select * from public.ledger_entries
      where booking_id=new.id and status='posted' and reversal_of is null
    loop
      perform private.post_ledger_line(v_entry.account_id,new.id,'Reversal · '||v_entry.description,
        v_entry.credit,v_entry.debit,'posted',new.created_by,'reversal:'||v_entry.id,v_entry.id);
      update public.ledger_entries set status='reversed' where id=v_entry.id;
    end loop;
  end if;
  return new;
end;
$$;

create or replace function private.post_verified_payment_to_ledger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_party_account uuid;
  v_counter_account uuid;
  v_driver_account uuid;
  v_party_name text;
  v_mobile text;
  v_status text:='posted';
  v_booking_status text;
  v_counter_type text;
  v_counter_name text;
begin
  if new.status not in ('received','paid') or old.status is not distinct from new.status then return new; end if;
  if new.party_id is null then raise exception 'A party must be selected before posting a payment.'; end if;
  if new.booking_id is not null then
    select status into v_booking_status from public.bookings where id=new.booking_id;
    if v_booking_status is distinct from 'completed' then v_status:='pending'; end if;
  end if;

  if new.party_type='customer' then
    select name,mobile into v_party_name,v_mobile from public.customers where id=new.party_id;
  elsif new.party_type='vendor' then
    select name,mobile into v_party_name,v_mobile from public.vendors where id=new.party_id;
  elsif new.party_type='driver' then
    select full_name,mobile into v_party_name,v_mobile from public.profiles where user_id=new.party_id;
  else
    v_party_name:='Other Party';
  end if;
  v_party_account:=private.ensure_ledger_account(new.party_type,new.party_id,coalesce(v_party_name,'Party'),v_mobile);

  if new.direction='received_by_us' then
    perform private.post_ledger_line(v_party_account,new.booking_id,'Payment received · '||coalesce(new.reference_note,new.id::text),0,new.amount,v_status,new.recorded_by,'payment:'||new.id||':party');
  elsif new.direction='paid_by_us' then
    perform private.post_ledger_line(v_party_account,new.booking_id,'Payment paid · '||coalesce(new.reference_note,new.id::text),new.amount,0,v_status,new.recorded_by,'payment:'||new.id||':party');
  else
    raise exception 'Unsupported payment direction.';
  end if;

  if new.direction='received_by_us' and new.party_type='customer' and new.collected_by='driver' and new.booking_id is not null then
    v_driver_account:=private.ensure_ledger_account('driver',new.recorded_by,coalesce((select full_name from public.profiles where user_id=new.recorded_by),'Driver'),(select mobile from public.profiles where user_id=new.recorded_by));
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Customer cash held by driver · '||coalesce(new.reference_note,new.id::text),new.amount,0,v_status,new.recorded_by,'payment:'||new.id||':driver-held');
  else
    if new.mode='cash' then v_counter_type:='cash';v_counter_name:='Office Cash';
    elsif new.mode in ('online','bank_transfer') then v_counter_type:='bank';v_counter_name:='Office Bank';
    else v_counter_type:='other';v_counter_name:='Other Settlement Control'; end if;
    v_counter_account:=private.ensure_ledger_account(v_counter_type,null,v_counter_name,null);
    if new.direction='received_by_us' then
      perform private.post_ledger_line(v_counter_account,new.booking_id,'Payment received control · '||new.id,new.amount,0,v_status,new.recorded_by,'payment:'||new.id||':counterpart');
    else
      perform private.post_ledger_line(v_counter_account,new.booking_id,'Payment paid control · '||new.id,0,new.amount,v_status,new.recorded_by,'payment:'||new.id||':counterpart');
    end if;
  end if;
  return new;
end;
$$;

create or replace function private.post_driver_settlement_to_ledger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_driver_account uuid;v_expense_account uuid;v_driver_name text;v_mobile text;
begin
  select full_name,mobile into v_driver_name,v_mobile from public.profiles where user_id=new.driver_id;
  v_driver_account:=private.ensure_ledger_account('driver',new.driver_id,coalesce(v_driver_name,'Driver'),v_mobile);
  if new.direction='payable_to_driver' then
    v_expense_account:=private.ensure_ledger_account('other',null,'Driver Earnings Expense',null);
    perform private.post_ledger_line(v_expense_account,new.booking_id,'Driver earning expense · '||coalesce(new.reference_note,new.id::text),new.amount,0,'posted',new.recorded_by,'driver_settlement:'||new.id||':expense');
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Driver earning payable · '||coalesce(new.reference_note,new.id::text),0,new.amount,'posted',new.recorded_by,'driver_settlement:'||new.id||':driver');
  elsif new.direction='receivable_from_driver' then
    v_expense_account:=private.ensure_ledger_account('other',null,'Driver Receivable / Advance',null);
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Driver advance / receivable · '||coalesce(new.reference_note,new.id::text),new.amount,0,'posted',new.recorded_by,'driver_settlement:'||new.id||':driver');
    perform private.post_ledger_line(v_expense_account,new.booking_id,'Driver advance control · '||coalesce(new.reference_note,new.id::text),0,new.amount,'posted',new.recorded_by,'driver_settlement:'||new.id||':control');
  end if;
  return new;
end;
$$;

create or replace function private.post_approved_expense_to_ledger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_expense_account uuid;v_driver_account uuid;v_cash_account uuid;v_driver_name text;v_mobile text;v_cash_type text;v_cash_name text;
begin
  if new.status<>'approved' or old.status is not distinct from 'approved' then return new; end if;
  v_expense_account:=private.ensure_ledger_account('other',null,'Expense · '||coalesce(new.category,'Other'),null);
  perform private.post_ledger_line(v_expense_account,new.booking_id,'Approved trip expense · '||new.id,new.amount,0,'posted',new.driver_id,'expense:'||new.id||':expense');
  if new.paid_by='driver' then
    select full_name,mobile into v_driver_name,v_mobile from public.profiles where user_id=new.driver_id;
    v_driver_account:=private.ensure_ledger_account('driver',new.driver_id,coalesce(v_driver_name,'Driver'),v_mobile);
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Driver expense reimbursement payable · '||new.id,0,new.amount,'posted',new.driver_id,'expense:'||new.id||':driver');
  else
    v_cash_type:=case when new.payment_method in ('online','bank_transfer') then 'bank' else 'cash' end;
    v_cash_name:=case when v_cash_type='bank' then 'Office Bank' else 'Office Cash' end;
    v_cash_account:=private.ensure_ledger_account(v_cash_type,null,v_cash_name,null);
    perform private.post_ledger_line(v_cash_account,new.booking_id,'Company-paid expense · '||new.id,0,new.amount,'posted',new.driver_id,'expense:'||new.id||':cash');
  end if;
  return new;
end;
$$;

create or replace function private.post_approved_fuel_log_to_ledger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_expense_account uuid;v_driver_account uuid;v_cash_account uuid;v_driver_name text;v_mobile text;v_cash_type text;v_cash_name text;
begin
  if new.status<>'approved' or old.status is not distinct from 'approved' then return new; end if;
  v_expense_account:=private.ensure_ledger_account('other',null,'Fuel / '||upper(coalesce(new.fuel_type,'OTHER'))||' Expense',null);
  perform private.post_ledger_line(v_expense_account,new.booking_id,'Approved fuel expense · '||new.id,new.amount,0,'posted',new.driver_id,'fuel_log:'||new.id||':expense');
  if new.paid_by='driver' then
    select full_name,mobile into v_driver_name,v_mobile from public.profiles where user_id=new.driver_id;
    v_driver_account:=private.ensure_ledger_account('driver',new.driver_id,coalesce(v_driver_name,'Driver'),v_mobile);
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Driver fuel reimbursement payable · '||new.id,0,new.amount,'posted',new.driver_id,'fuel_log:'||new.id||':driver');
  else
    v_cash_type:=case when new.paid_by='company_card' then 'bank' else 'cash' end;
    v_cash_name:=case when v_cash_type='bank' then 'Office Bank' else 'Office Cash' end;
    v_cash_account:=private.ensure_ledger_account(v_cash_type,null,v_cash_name,null);
    perform private.post_ledger_line(v_cash_account,new.booking_id,'Company-paid fuel expense · '||new.id,0,new.amount,'posted',new.driver_id,'fuel_log:'||new.id||':cash');
  end if;
  return new;
end;
$$;

drop trigger if exists post_booking_financial_terms on public.booking_financials;
create trigger post_booking_financial_terms after insert or update on public.booking_financials
for each row execute function private.post_booking_financial_terms();
drop trigger if exists handle_booking_ledger_lifecycle on public.bookings;
create trigger handle_booking_ledger_lifecycle after update of status on public.bookings
for each row execute function private.handle_booking_ledger_lifecycle();
drop trigger if exists post_verified_payment_to_ledger on public.payments;
create trigger post_verified_payment_to_ledger after update of status on public.payments
for each row execute function private.post_verified_payment_to_ledger();
drop trigger if exists post_driver_settlement_to_ledger on public.driver_settlements;
create trigger post_driver_settlement_to_ledger after insert on public.driver_settlements
for each row execute function private.post_driver_settlement_to_ledger();
drop trigger if exists post_approved_expense_to_ledger on public.expenses;
create trigger post_approved_expense_to_ledger after update of status on public.expenses
for each row execute function private.post_approved_expense_to_ledger();
drop trigger if exists post_approved_fuel_log_to_ledger on public.fuel_logs;
create trigger post_approved_fuel_log_to_ledger after update of status on public.fuel_logs
for each row execute function private.post_approved_fuel_log_to_ledger();

-- A completed booking releases its pending booking/payment lines to the live ledger; cancellation reverses posted lines.
create or replace function private.post_booking_financial_terms()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_booking public.bookings%rowtype;
  v_account uuid;
  v_status text;
  v_name text;
  v_mobile text;
begin
  select * into v_booking from public.bookings where id=new.booking_id;
  if v_booking.id is null then raise exception 'Booking not found for financial terms.'; end if;
  if exists(select 1 from public.ledger_entries where booking_id=new.booking_id and status='posted' and source_key like 'booking:%') then
    raise exception 'Posted booking financials are locked. Use a separate adjustment entry.';
  end if;
  delete from public.ledger_entries where booking_id=new.booking_id and status='pending' and source_key like 'booking:%';
  v_status:=case when v_booking.status='completed' then 'posted' else 'pending' end;

  if new.collection_holder<>'vendor' and new.customer_fare>0 then
    select c.name,c.mobile into v_name,v_mobile from public.customers c where c.id=new.customer_id;
    v_account:=private.ensure_ledger_account('customer',new.customer_id,coalesce(v_name,v_booking.customer_name),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Customer receivable · '||v_booking.booking_code,new.customer_fare,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':customer');
  end if;
  if new.vendor_settlement_direction='payable_to_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor payable · '||v_booking.booking_code,0,new.vendor_settlement_amount,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  elsif new.vendor_settlement_direction='receivable_from_vendor' then
    select v.name,v.mobile into v_name,v_mobile from public.vendors v where v.id=new.vendor_settlement_party_id;
    v_account:=private.ensure_ledger_account('vendor',new.vendor_settlement_party_id,coalesce(v_name,'Vendor'),v_mobile);
    perform private.post_ledger_line(v_account,new.booking_id,'Vendor receivable · '||v_booking.booking_code,new.vendor_settlement_amount,0,v_status,v_booking.created_by,'booking:'||new.booking_id||':vendor');
  end if;
  if new.commission_payable>0 then
    v_account:=private.ensure_ledger_account('other',null,'Commission Payable',null);
    perform private.post_ledger_line(v_account,new.booking_id,'Commission payable · '||v_booking.booking_code,0,new.commission_payable,v_status,v_booking.created_by,'booking:'||new.booking_id||':commission');
  end if;
  if new.owner_agreed_income>0 then
    v_account:=private.ensure_ledger_account('owner',null,'BOWT Operating Revenue',null);
    perform private.post_ledger_line(v_account,new.booking_id,'BOWT agreed trip income · '||v_booking.booking_code,0,new.owner_agreed_income,v_status,v_booking.created_by,'booking:'||new.booking_id||':revenue');
  end if;
  return new;
end;
$$;

drop policy if exists "admin manage ledger accounts" on public.ledger_accounts;
drop policy if exists "admin manage ledger entries" on public.ledger_entries;
create policy "read ledger accounts by admin or owner" on public.ledger_accounts
for select to authenticated using (
  (select private.is_admin())
  or (party_type='driver' and party_id=(select auth.uid()))
  or (party_type='vendor' and party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid())))
);
create policy "admin insert ledger accounts" on public.ledger_accounts
for insert to authenticated with check ((select private.is_admin()));
create policy "admin update ledger accounts" on public.ledger_accounts
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete ledger accounts" on public.ledger_accounts
for delete to authenticated using ((select private.is_admin()));

create policy "read ledger entries by admin or owner" on public.ledger_entries
for select to authenticated using (
  (select private.is_admin())
  or exists(
    select 1 from public.ledger_accounts a
    where a.id=ledger_entries.account_id
      and ((a.party_type='driver' and a.party_id=(select auth.uid()))
        or (a.party_type='vendor' and a.party_id in (select v.id from public.vendors v where v.user_id=(select auth.uid()))))
  )
);
create policy "admin insert ledger entries" on public.ledger_entries
for insert to authenticated with check ((select private.is_admin()));
create policy "admin update ledger entries" on public.ledger_entries
for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "admin delete ledger entries" on public.ledger_entries
for delete to authenticated using ((select private.is_admin()));
grant select,insert,update,delete on public.ledger_accounts to authenticated;
grant select,insert,update,delete on public.ledger_entries to authenticated;

revoke all on function private.ensure_ledger_account(text,uuid,text,text) from public,anon,authenticated;
revoke all on function private.post_ledger_line(uuid,uuid,text,numeric,numeric,text,uuid,text,uuid) from public,anon,authenticated;
revoke all on function private.post_booking_financial_terms() from public,anon,authenticated;
revoke all on function private.handle_booking_ledger_lifecycle() from public,anon,authenticated;
revoke all on function private.post_verified_payment_to_ledger() from public,anon,authenticated;
revoke all on function private.post_driver_settlement_to_ledger() from public,anon,authenticated;
revoke all on function private.post_approved_expense_to_ledger() from public,anon,authenticated;
revoke all on function private.post_approved_fuel_log_to_ledger() from public,anon,authenticated;

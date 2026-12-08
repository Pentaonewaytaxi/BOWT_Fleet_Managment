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
    -- The booking accrual is reversed, but real payments already received/paid remain posted for refund/recovery.
    update public.ledger_entries set status='posted'
    where booking_id=new.id and status='pending' and source_key like 'payment:%';
    update public.ledger_entries set status='reversed'
    where booking_id=new.id and status='pending' and source_key like 'booking:%';
    for v_entry in
      select * from public.ledger_entries
      where booking_id=new.id and status='posted' and reversal_of is null and source_key like 'booking:%'
    loop
      perform private.post_ledger_line(v_entry.account_id,new.id,'Reversal · '||v_entry.description,
        v_entry.credit,v_entry.debit,'posted',new.created_by,'reversal:'||v_entry.id,v_entry.id);
      update public.ledger_entries set status='reversed' where id=v_entry.id;
    end loop;
  end if;
  return new;
end;
$$;
revoke all on function private.handle_booking_ledger_lifecycle() from public,anon,authenticated;

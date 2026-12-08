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
  elsif new.direction='recoverable_from_driver' then
    v_expense_account:=private.ensure_ledger_account('other',null,'Driver Receivable / Advance',null);
    perform private.post_ledger_line(v_driver_account,new.booking_id,'Driver advance / receivable · '||coalesce(new.reference_note,new.id::text),new.amount,0,'posted',new.recorded_by,'driver_settlement:'||new.id||':driver');
    perform private.post_ledger_line(v_expense_account,new.booking_id,'Driver advance control · '||coalesce(new.reference_note,new.id::text),0,new.amount,'posted',new.recorded_by,'driver_settlement:'||new.id||':control');
  end if;
  return new;
end;
$$;
revoke all on function private.post_driver_settlement_to_ledger() from public,anon,authenticated;

alter function public.driver_record_customer_collection(uuid,numeric,text,text) set schema private;
revoke all on function private.driver_record_customer_collection(uuid,numeric,text,text) from public,anon,authenticated;
grant execute on function private.driver_record_customer_collection(uuid,numeric,text,text) to authenticated;

create or replace function public.driver_record_customer_collection(
  p_booking_id uuid,
  p_amount numeric,
  p_mode text,
  p_reference_note text default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $$
  select private.driver_record_customer_collection($1,$2,$3,$4);
$$;
revoke all on function public.driver_record_customer_collection(uuid,numeric,text,text) from public,anon;
grant execute on function public.driver_record_customer_collection(uuid,numeric,text,text) to authenticated;
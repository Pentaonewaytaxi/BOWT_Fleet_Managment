insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('trip-receipts','trip-receipts',false,10485760,array['image/jpeg','image/png','application/pdf'])
on conflict(id) do nothing;
create policy "drivers upload own trip receipts" on storage.objects
for insert to authenticated
with check (
  bucket_id='trip-receipts'
  and (storage.foldername(name))[1]=(select auth.uid())::text
);
create policy "drivers and admin read trip receipts" on storage.objects
for select to authenticated
using (
  bucket_id='trip-receipts'
  and ((storage.foldername(name))[1]=(select auth.uid())::text or (select private.is_admin()))
);
create policy "admin manages trip receipts" on storage.objects
for all to authenticated
using (bucket_id='trip-receipts' and (select private.is_admin()))
with check (bucket_id='trip-receipts' and (select private.is_admin()));

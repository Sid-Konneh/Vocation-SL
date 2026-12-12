-- Vocation SL — Mami-Koker attachments: photos, PDFs and voice notes on
-- tasks, services and chat messages. Run after tenders_and_mami_koker.sql.
-- Safe to re-run.
--
-- Files live in the PRIVATE bucket gig-files under <uploader id>/...; the app
-- shows them with short-lived signed links. Each item may carry up to 5
-- attachments: [{kind: image|pdf|audio, path, name, size, duration_ms}].

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gig-files', 'gig-files', false, 6291456,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf',
              'audio/mp4', 'audio/m4a', 'audio/x-m4a', 'audio/aac', 'audio/wav', 'audio/x-wav', 'audio/webm', 'audio/ogg', 'audio/mpeg'])
on conflict (id) do update set public = false, file_size_limit = 6291456, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "signed-in users read gig files" on storage.objects;
create policy "signed-in users read gig files" on storage.objects for select to authenticated
  using (bucket_id = 'gig-files');

drop policy if exists "users upload own gig files" on storage.objects;
create policy "users upload own gig files" on storage.objects for insert to authenticated
  with check (bucket_id = 'gig-files' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "users delete own gig files" on storage.objects;
create policy "users delete own gig files" on storage.objects for delete to authenticated
  using (bucket_id = 'gig-files' and (storage.foldername(name))[1] = auth.uid()::text);

alter table public.gig_tasks add column if not exists attachments jsonb not null default '[]';
alter table public.gig_services add column if not exists attachments jsonb not null default '[]';
alter table public.gig_messages add column if not exists attachments jsonb not null default '[]';

-- A message may be only an attachment (a photo or voice note with no text).
alter table public.gig_messages drop constraint if exists gig_messages_body_check;
alter table public.gig_messages drop constraint if exists gig_messages_body_or_file;
alter table public.gig_messages add constraint gig_messages_body_or_file
  check (char_length(body) <= 2000 and (char_length(trim(body)) >= 1 or jsonb_array_length(attachments) > 0));

-- Attachments must be a short list of the owner's own files.
create or replace function private_gig_check_files(p_files jsonb, p_owner uuid) returns void
language plpgsql immutable as $$
declare f jsonb;
begin
  if p_files is null then return; end if;
  if jsonb_typeof(p_files) <> 'array' then raise exception 'Attachments are not valid.'; end if;
  if jsonb_array_length(p_files) > 5 then raise exception 'You can add up to 5 files.'; end if;
  for f in select * from jsonb_array_elements(p_files) loop
    if coalesce(f->>'kind', '') not in ('image', 'pdf', 'audio') then raise exception 'Only photos, PDFs and voice notes can be added.'; end if;
    if coalesce(f->>'path', '') not like p_owner::text || '/%' then raise exception 'Attachments must be your own files.'; end if;
  end loop;
end $$;

create or replace function public.gig_files_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare owner uuid;
begin
  -- to_jsonb: each table names its owner column differently.
  owner := (to_jsonb(new) ->> case tg_table_name when 'gig_tasks' then 'client_id' when 'gig_services' then 'worker_id' else 'sender_id' end)::uuid;
  if tg_op = 'UPDATE' and new.attachments is not distinct from old.attachments then return new; end if;
  perform private_gig_check_files(new.attachments, owner);
  return new;
end $$;

drop trigger if exists gig_tasks_files on public.gig_tasks;
create trigger gig_tasks_files before insert or update of attachments on public.gig_tasks
  for each row execute function public.gig_files_guard();
drop trigger if exists gig_services_files on public.gig_services;
create trigger gig_services_files before insert or update of attachments on public.gig_services
  for each row execute function public.gig_files_guard();
drop trigger if exists gig_messages_files on public.gig_messages;
create trigger gig_messages_files before insert on public.gig_messages
  for each row execute function public.gig_files_guard();

-- Chat previews and alerts say what was sent when there is no text.
create or replace function private_gig_preview(p_body text, p_files jsonb) returns text
language sql immutable as $$
  select case
    when coalesce(trim(p_body), '') <> '' then left(p_body, 200)
    when exists (select 1 from jsonb_array_elements(p_files) f where f->>'kind' = 'audio') then '🎤 Voice note'
    when exists (select 1 from jsonb_array_elements(p_files) f where f->>'kind' = 'image') then '📷 Photo'
    else '📎 PDF' end;
$$;

create or replace function public.gig_messages_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  th record;
  other uuid;
  sender_name text;
  preview text := private_gig_preview(new.body, new.attachments);
begin
  select * into th from public.gig_threads where id = new.thread_id;
  update public.gig_threads set last_message = preview, last_message_at = new.created_at where id = th.id;
  -- The offer itself already sent an alert.
  if new.body like 'Offer: SLE %' and new.sender_id = th.worker_id
     and th.created_at > now() - interval '5 seconds' then
    return null;
  end if;
  other := case when new.sender_id = th.client_id then th.worker_id else th.client_id end;
  sender_name := case when new.sender_id = th.client_id then th.client_name else th.worker_name end;
  perform private_notify(other, 'gig', 'Message from ' || sender_name, left(preview, 140), '/mami-koker/chat/' || th.id);
  return null;
end $$;

-- The scam check reads the text only; an empty body is fine with a file.
create or replace function public.gig_messages_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select suspended from public.profiles where id = auth.uid()), false) then
    raise exception 'Your account is suspended.';
  end if;
  perform private_gig_scam_check(new.body);
  new.body := trim(coalesce(new.body, ''));
  new.created_at := now();
  return new;
end $$;

notify pgrst, 'reload schema';

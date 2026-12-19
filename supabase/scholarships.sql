-- Vocation SL — Scholarships. Safe to re-run. Needs tenders_and_mami_koker.sql
-- and tenders_employers_invoices.sql (private_name, private_notify, private_my_company).
--
--   * Admins and organisations (members of an employer company) post scholarships.
--     Admins can publish at once; organisations' scholarships wait for admin approval.
--   * Free to post: no invoice.
--   * Scholarship alerts are ON for everyone (switch off in Notification settings).

alter table public.profiles add column if not exists scholarship_alerts boolean not null default true;

create table if not exists public.scholarships (
  id               text primary key default gen_random_uuid()::text,
  title            text not null check (char_length(title) between 5 and 200),
  provider         text not null check (char_length(provider) between 2 and 160),
  level            text not null check (level in ('secondary', 'certificate', 'undergraduate', 'masters', 'phd', 'shortCourse', 'other')),
  funding          text not null default 'full' check (funding in ('full', 'partial', 'other')),
  award            text not null default '',   -- what it pays for, e.g. "Tuition, flights and a monthly stipend"
  study_location   text not null default '',   -- e.g. "Sierra Leone", "United Kingdom", "Online"
  fields           text not null default '',   -- fields of study, free text
  summary          text not null default '',
  description      text not null default '',
  eligibility      text[] not null default '{}',
  documents_required text[] not null default '{}',
  how_to_apply     text not null default '',
  apply_email      text not null default '',
  apply_url        text not null default '',
  document_url     text not null default '',
  deadline         timestamptz not null,
  status           text not null default 'pending' check (status in ('pending', 'published', 'rejected', 'removed')),
  review_note      text not null default '',
  company_id       text references public.companies(id) on delete set null,
  posted_by        uuid references auth.users(id) on delete set null default auth.uid(),
  poster_name      text not null default '',
  created_at       timestamptz not null default now(),
  published_at     timestamptz
);
create index if not exists scholarships_live_idx on public.scholarships (status, deadline desc);

alter table public.scholarships enable row level security;

drop policy if exists "read scholarships" on public.scholarships;
create policy "read scholarships" on public.scholarships for select to authenticated
  using (status = 'published' or posted_by = auth.uid() or public.admin_level() >= 1);

drop policy if exists "submit scholarships" on public.scholarships;
create policy "submit scholarships" on public.scholarships for insert to authenticated
  with check (posted_by = auth.uid() and (public.admin_level() >= 2 or private_my_company() is not null));

drop policy if exists "edit scholarships" on public.scholarships;
create policy "edit scholarships" on public.scholarships for update to authenticated
  using ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 2)
  with check ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 2);

drop policy if exists "delete scholarships" on public.scholarships;
create policy "delete scholarships" on public.scholarships for delete to authenticated
  using ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 3);

create or replace function public.scholarships_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select suspended from public.profiles where id = auth.uid()), false) then
    raise exception 'Your account is suspended.';
  end if;
  if public.admin_level() < 2 then
    new.company_id := private_my_company();
    if new.company_id is null then
      raise exception 'Only organisations can post scholarships. Create your employer account first.';
    end if;
  else
    new.company_id := null;
  end if;
  if new.deadline < now() then raise exception 'The closing date has already passed.'; end if;
  if new.apply_email = '' and new.apply_url = '' and new.how_to_apply = '' then
    raise exception 'Say how students apply: an email, a link, or instructions.';
  end if;
  new.poster_name := private_name(auth.uid());
  if public.admin_level() >= 2 and new.status = 'published' then
    new.published_at := now();
  else
    new.status := 'pending';
    new.published_at := null;
  end if;
  return new;
end $$;

drop trigger if exists scholarships_before_insert on public.scholarships;
create trigger scholarships_before_insert before insert on public.scholarships
  for each row execute function public.scholarships_before_insert();

-- Alerts: admins when one waits; the poster and everyone with alerts on when it goes live.
create or replace function public.scholarships_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'pending' and (tg_op = 'INSERT' or old.status is distinct from 'pending') then
    insert into public.notifications (user_id, type, title, body, link)
    select a.user_id, 'scholarshipAdmin', 'Scholarship waiting for approval', format('%s: %s', new.provider, new.title), '/admin/scholarships'
    from public.admins a where a.role in ('owner', 'admin', 'moderator');
  end if;

  if new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published') then
    update public.scholarships set published_at = coalesce(published_at, now()) where id = new.id and published_at is null;
    if new.posted_by is not null and new.posted_by is distinct from auth.uid() then
      perform private_notify(new.posted_by, 'scholarship', 'Your scholarship is live', new.title, '/scholarships/' || new.id);
    end if;
    insert into public.notifications (user_id, type, title, body, link)
    select p.id, 'scholarship', 'New scholarship: ' || new.title,
           format('%s · closes %s', new.provider, to_char(new.deadline at time zone 'UTC', 'FMDD Mon YYYY')), '/scholarships/' || new.id
    from public.profiles p
    where p.scholarship_alerts and not coalesce(p.suspended, false) and p.id is distinct from new.posted_by;
  end if;

  if tg_op = 'UPDATE' and new.status = 'rejected' and old.status = 'pending' and new.posted_by is not null then
    perform private_notify(new.posted_by, 'scholarship', 'Scholarship not approved',
      format('"%s" was not approved.%s', new.title, case when new.review_note = '' then '' else ' ' || new.review_note end), '/scholarships/mine');
  end if;
  return null;
end $$;

drop trigger if exists scholarships_after_change on public.scholarships;
create trigger scholarships_after_change after insert or update of status on public.scholarships
  for each row execute function public.scholarships_after_change();

create or replace function public.admin_review_scholarship(p_id text, p_status text, p_note text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.admin_level() < 2 then raise exception 'Only moderators and admins can review scholarships.'; end if;
  if p_status not in ('published', 'rejected', 'removed', 'pending') then raise exception 'Unknown status %', p_status; end if;
  update public.scholarships set status = p_status, review_note = coalesce(p_note, '') where id = p_id;
  if not found then raise exception 'Scholarship not found.'; end if;
end $$;

-- The caller's scholarship settings: alerts, and whether they can post.
create or replace function public.my_scholarship_settings() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  cid text := private_my_company();
begin
  return jsonb_build_object(
    'alerts', coalesce((select scholarship_alerts from public.profiles where id = auth.uid()), true),
    'admin', public.admin_level() >= 2,
    'company', (select name from public.companies where id = cid));
end $$;

create or replace function public.set_scholarship_alerts(p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;
  update public.profiles set scholarship_alerts = coalesce(p_on, true) where id = auth.uid();
end $$;

-- Scholarship documents (PDF), uploaded into the uploader's own folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('scholarship-docs', 'scholarship-docs', true, 10485760, array['application/pdf'])
on conflict (id) do update set public = true, file_size_limit = 10485760, allowed_mime_types = array['application/pdf'];

drop policy if exists "scholarship docs are public" on storage.objects;
create policy "scholarship docs are public" on storage.objects for select using (bucket_id = 'scholarship-docs');

drop policy if exists "users upload own scholarship docs" on storage.objects;
create policy "users upload own scholarship docs" on storage.objects for insert to authenticated
  with check (bucket_id = 'scholarship-docs' and (storage.foldername(name))[1] = auth.uid()::text);

notify pgrst, 'reload schema';

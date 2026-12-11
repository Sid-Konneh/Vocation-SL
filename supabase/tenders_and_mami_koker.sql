-- Vocation SL — Tenders and Mami-Koker (tasks and services for all users).
-- Safe to re-run. Run the whole file in Supabase → SQL Editor.
--
-- Tenders: procurement notices (RFQ, RFP, EOI, consultancy). Admins publish
-- straight away; anyone else's tender waits for admin approval. Users who
-- switch on tender alerts get an alert for each tender that goes live.
--
-- Mami-Koker: any user can post a paid task or offer a service, and any user
-- can send an offer on a task. Money never goes through Vocation SL: the
-- client and the worker agree and pay each other directly. Clients and
-- workers talk in the app, and rate each other when a task is done.

-- ---------------------------------------------------------------------------
-- 0. Shared: alert links and user settings
-- ---------------------------------------------------------------------------

-- Where an alert opens in the app (e.g. /tenders/<id>). Old alerts have none.
alter table public.notifications add column if not exists link text;

alter table public.profiles add column if not exists tender_alerts boolean not null default false;
alter table public.profiles add column if not exists gig_alerts boolean not null default false;
alter table public.profiles add column if not exists gig_terms_at timestamptz;

-- The caller's Tenders / Mami-Koker settings.
create or replace function public.my_market_settings() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('tender_alerts', coalesce(tender_alerts, false), 'gig_alerts', coalesce(gig_alerts, false),
                            'gig_terms_at', gig_terms_at)
  from public.profiles where id = auth.uid();
$$;

create or replace function public.set_market_alerts(p_tenders boolean default null, p_gigs boolean default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;
  update public.profiles
     set tender_alerts = coalesce(p_tenders, tender_alerts),
         gig_alerts = coalesce(p_gigs, gig_alerts)
   where id = auth.uid();
end $$;

-- Mami-Koker rules: 18 or older, no fees up front, payment is between users.
create or replace function public.accept_gig_terms() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;
  update public.profiles set gig_terms_at = coalesce(gig_terms_at, now()) where id = auth.uid();
end $$;

-- Raises a clear error unless the caller can use Mami-Koker.
create or replace function private_gig_guard() returns uuid
language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  p record;
begin
  if uid is null then raise exception 'Please sign in again.'; end if;
  select suspended, gig_terms_at into p from public.profiles where id = uid;
  if coalesce(p.suspended, false) then raise exception 'Your account is suspended.'; end if;
  if p.gig_terms_at is null then raise exception 'Please read and accept the Mami-Koker rules first.'; end if;
  return uid;
end $$;
revoke all on function private_gig_guard() from public, anon;
grant execute on function private_gig_guard() to authenticated;

-- Blocks the most common scam wording (fees asked up front).
create or replace function private_gig_scam_check(p_text text) returns void
language plpgsql immutable as $$
begin
  if coalesce(p_text, '') ~* '(registration|processing|application|joining|training|clearance|medical)\s+fee' then
    raise exception 'Posts that ask for a fee up front are not allowed on Mami-Koker.';
  end if;
end $$;

create or replace function private_name(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(trim(full_name), ''), 'A Vocation SL user') from public.profiles where id = p_user;
$$;
revoke all on function private_name(uuid) from public, anon, authenticated;

create or replace function private_notify(p_user uuid, p_type text, p_title text, p_body text, p_link text) returns void
language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, type, title, body, link) values (p_user, p_type, p_title, p_body, p_link);
$$;
revoke all on function private_notify(uuid, text, text, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1. Tenders
-- ---------------------------------------------------------------------------

create table if not exists public.tenders (
  id                     text primary key default gen_random_uuid()::text,
  title                  text not null check (char_length(title) between 5 and 200),
  issuer                 text not null check (char_length(issuer) between 2 and 160),
  reference              text not null default '',
  category               text not null check (category in ('goods', 'works', 'services', 'consultancy')),
  location               text not null default '',
  summary                text not null default '',
  description            text not null default '',
  documents_required     text[] not null default '{}',
  how_to_submit          text not null default '',
  submit_email           text not null default '',
  submit_url             text not null default '',
  document_url           text not null default '',
  deadline               timestamptz not null,
  clarification_deadline timestamptz,
  site_visit             text not null default '',
  status                 text not null default 'pending' check (status in ('pending', 'published', 'rejected', 'removed')),
  review_note            text not null default '',
  posted_by              uuid references auth.users(id) on delete set null default auth.uid(),
  poster_name            text not null default '',
  created_at             timestamptz not null default now(),
  published_at           timestamptz
);
create index if not exists tenders_live_idx on public.tenders (status, deadline desc);

alter table public.tenders enable row level security;

drop policy if exists "read tenders" on public.tenders;
create policy "read tenders" on public.tenders for select to authenticated
  using (status = 'published' or posted_by = auth.uid() or public.admin_level() >= 1);

drop policy if exists "submit tenders" on public.tenders;
create policy "submit tenders" on public.tenders for insert to authenticated
  with check (posted_by = auth.uid());

-- Posters can fix a tender while it waits for approval; admins at any time.
drop policy if exists "edit tenders" on public.tenders;
create policy "edit tenders" on public.tenders for update to authenticated
  using ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 2)
  with check ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 2);

drop policy if exists "delete tenders" on public.tenders;
create policy "delete tenders" on public.tenders for delete to authenticated
  using ((posted_by = auth.uid() and status = 'pending') or public.admin_level() >= 3);

-- New tenders: admins' go live at once; everyone else's wait for approval.
create or replace function public.tenders_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select suspended from public.profiles where id = auth.uid()), false) then
    raise exception 'Your account is suspended.';
  end if;
  if new.deadline < now() then raise exception 'The closing date has already passed.'; end if;
  if new.submit_email = '' and new.submit_url = '' and new.how_to_submit = '' then
    raise exception 'Say how bidders submit: an email, a link, or where to deliver the bid.';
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

drop trigger if exists tenders_before_insert on public.tenders;
create trigger tenders_before_insert before insert on public.tenders
  for each row execute function public.tenders_before_insert();

-- Alerts: admins when a tender waits; the poster and opted-in users when it goes live.
create or replace function public.tenders_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'pending' and (tg_op = 'INSERT' or old.status is distinct from 'pending') then
    insert into public.notifications (user_id, type, title, body, link)
    select a.user_id, 'tenderAdmin', 'Tender waiting for approval', format('%s: %s', new.issuer, new.title), '/admin/tenders'
    from public.admins a where a.role in ('owner', 'admin', 'moderator');
  end if;

  if new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published') then
    update public.tenders set published_at = coalesce(published_at, now()) where id = new.id and published_at is null;
    if new.posted_by is not null and new.posted_by is distinct from auth.uid() then
      perform private_notify(new.posted_by, 'tender', 'Your tender is live', new.title, '/tenders/' || new.id);
    end if;
    insert into public.notifications (user_id, type, title, body, link)
    select p.id, 'tender', 'New tender: ' || new.title,
           format('%s · closes %s', new.issuer, to_char(new.deadline at time zone 'UTC', 'FMDD Mon YYYY')), '/tenders/' || new.id
    from public.profiles p
    where p.tender_alerts and not coalesce(p.suspended, false) and p.id is distinct from new.posted_by;
  end if;

  if tg_op = 'UPDATE' and new.status = 'rejected' and old.status = 'pending' and new.posted_by is not null then
    perform private_notify(new.posted_by, 'tender', 'Tender not approved',
      format('"%s" was not approved.%s', new.title, case when new.review_note = '' then '' else ' ' || new.review_note end), '/tenders/mine');
  end if;
  return null;
end $$;

drop trigger if exists tenders_after_change on public.tenders;
create trigger tenders_after_change after insert or update of status on public.tenders
  for each row execute function public.tenders_after_change();

-- Admins approve, reject or remove a tender.
create or replace function public.admin_review_tender(p_id text, p_status text, p_note text default '') returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.admin_level() < 2 then raise exception 'Only moderators and admins can review tenders.'; end if;
  if p_status not in ('published', 'rejected', 'removed', 'pending') then raise exception 'Unknown status %', p_status; end if;
  update public.tenders set status = p_status, review_note = coalesce(p_note, '') where id = p_id;
  if not found then raise exception 'Tender not found.'; end if;
end $$;

-- Tender documents (PDF), uploaded into the uploader's own folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('tender-docs', 'tender-docs', true, 10485760, array['application/pdf'])
on conflict (id) do update set public = true, file_size_limit = 10485760, allowed_mime_types = array['application/pdf'];

drop policy if exists "tender docs are public" on storage.objects;
create policy "tender docs are public" on storage.objects for select using (bucket_id = 'tender-docs');

drop policy if exists "users upload own tender docs" on storage.objects;
create policy "users upload own tender docs" on storage.objects for insert to authenticated
  with check (bucket_id = 'tender-docs' and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------------------------------------------------------------------------
-- 2. Mami-Koker tables
-- ---------------------------------------------------------------------------

create table if not exists public.gig_tasks (
  id           text primary key default gen_random_uuid()::text,
  client_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  client_name  text not null default '',
  title        text not null check (char_length(title) between 5 and 120),
  category     text not null check (char_length(category) between 2 and 40),
  description  text not null check (char_length(description) between 20 and 3000),
  budget_sle   integer check (budget_sle is null or budget_sle between 1 and 100000000),
  location     text not null default '',
  remote       boolean not null default false,
  needed_by    date,
  status       text not null default 'open' check (status in ('open', 'assigned', 'done', 'cancelled', 'removed')),
  worker_id    uuid references auth.users(id) on delete set null,
  offers_count integer not null default 0,
  created_at   timestamptz not null default now(),
  done_at      timestamptz
);
create index if not exists gig_tasks_open_idx on public.gig_tasks (status, created_at desc);
create index if not exists gig_tasks_client_idx on public.gig_tasks (client_id, created_at desc);

create table if not exists public.gig_offers (
  id          text primary key default gen_random_uuid()::text,
  task_id     text not null references public.gig_tasks(id) on delete cascade,
  worker_id   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  worker_name text not null default '',
  price_sle   integer not null check (price_sle between 1 and 100000000),
  days        integer check (days is null or days between 1 and 365),
  message     text not null check (char_length(message) between 10 and 1500),
  status      text not null default 'sent' check (status in ('sent', 'accepted', 'declined', 'withdrawn')),
  created_at  timestamptz not null default now(),
  unique (task_id, worker_id)
);
create index if not exists gig_offers_worker_idx on public.gig_offers (worker_id, created_at desc);

create table if not exists public.gig_services (
  id          text primary key default gen_random_uuid()::text,
  worker_id   uuid not null default auth.uid() references auth.users(id) on delete cascade,
  worker_name text not null default '',
  title       text not null check (char_length(title) between 5 and 120),
  category    text not null check (char_length(category) between 2 and 40),
  description text not null check (char_length(description) between 20 and 3000),
  price_sle   integer check (price_sle is null or price_sle between 1 and 100000000),
  price_unit  text not null default 'job' check (price_unit in ('job', 'hour', 'day')),
  location    text not null default '',
  remote      boolean not null default false,
  status      text not null default 'active' check (status in ('active', 'paused', 'removed')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists gig_services_live_idx on public.gig_services (status, category, created_at desc);

-- One conversation per client, worker and topic ('task:<id>' or 'service:<id>').
create table if not exists public.gig_threads (
  id              text primary key default gen_random_uuid()::text,
  topic           text not null,
  title           text not null default '',
  client_id       uuid not null references auth.users(id) on delete cascade,
  worker_id       uuid not null references auth.users(id) on delete cascade,
  client_name     text not null default '',
  worker_name     text not null default '',
  last_message    text not null default '',
  last_message_at timestamptz not null default now(),
  created_at      timestamptz not null default now(),
  unique (topic, client_id, worker_id)
);
create index if not exists gig_threads_client_idx on public.gig_threads (client_id, last_message_at desc);
create index if not exists gig_threads_worker_idx on public.gig_threads (worker_id, last_message_at desc);

create table if not exists public.gig_messages (
  id         text primary key default gen_random_uuid()::text,
  thread_id  text not null references public.gig_threads(id) on delete cascade,
  sender_id  uuid not null default auth.uid() references auth.users(id) on delete cascade,
  body       text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists gig_messages_thread_idx on public.gig_messages (thread_id, created_at);

create table if not exists public.gig_reviews (
  id         text primary key default gen_random_uuid()::text,
  task_id    text not null references public.gig_tasks(id) on delete cascade,
  from_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  from_name  text not null default '',
  to_id      uuid not null references auth.users(id) on delete cascade,
  rating     integer not null check (rating between 1 and 5),
  comment    text not null default '' check (char_length(comment) <= 500),
  created_at timestamptz not null default now(),
  unique (task_id, from_id)
);
create index if not exists gig_reviews_to_idx on public.gig_reviews (to_id, created_at desc);

create table if not exists public.gig_reports (
  id          text primary key default gen_random_uuid()::text,
  kind        text not null check (kind in ('task', 'service', 'user', 'thread')),
  target_id   text not null,
  title       text not null default '',
  reporter_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  reason      text not null check (char_length(reason) between 3 and 1000),
  status      text not null default 'open' check (status in ('open', 'resolved')),
  created_at  timestamptz not null default now()
);

alter table public.gig_tasks enable row level security;
alter table public.gig_offers enable row level security;
alter table public.gig_services enable row level security;
alter table public.gig_threads enable row level security;
alter table public.gig_messages enable row level security;
alter table public.gig_reviews enable row level security;
alter table public.gig_reports enable row level security;

-- Reads. All writes other than these inserts go through the functions below.
drop policy if exists "read gig tasks" on public.gig_tasks;
create policy "read gig tasks" on public.gig_tasks for select to authenticated
  using (status in ('open', 'assigned', 'done') or client_id = auth.uid() or worker_id = auth.uid() or public.admin_level() >= 1);

drop policy if exists "post gig tasks" on public.gig_tasks;
create policy "post gig tasks" on public.gig_tasks for insert to authenticated with check (client_id = auth.uid());

drop policy if exists "read gig offers" on public.gig_offers;
create policy "read gig offers" on public.gig_offers for select to authenticated
  using (worker_id = auth.uid() or public.admin_level() >= 1
         or exists (select 1 from public.gig_tasks t where t.id = task_id and t.client_id = auth.uid()));

drop policy if exists "send gig offers" on public.gig_offers;
create policy "send gig offers" on public.gig_offers for insert to authenticated with check (worker_id = auth.uid());

drop policy if exists "read gig services" on public.gig_services;
create policy "read gig services" on public.gig_services for select to authenticated
  using (status = 'active' or worker_id = auth.uid() or public.admin_level() >= 1);

drop policy if exists "add gig services" on public.gig_services;
create policy "add gig services" on public.gig_services for insert to authenticated with check (worker_id = auth.uid());

drop policy if exists "edit own gig services" on public.gig_services;
create policy "edit own gig services" on public.gig_services for update to authenticated
  using (worker_id = auth.uid() and status <> 'removed') with check (worker_id = auth.uid() and status in ('active', 'paused'));

drop policy if exists "read gig threads" on public.gig_threads;
create policy "read gig threads" on public.gig_threads for select to authenticated
  using (client_id = auth.uid() or worker_id = auth.uid() or public.admin_level() >= 2);

drop policy if exists "read gig messages" on public.gig_messages;
create policy "read gig messages" on public.gig_messages for select to authenticated
  using (public.admin_level() >= 2 or exists (select 1 from public.gig_threads t
         where t.id = thread_id and (t.client_id = auth.uid() or t.worker_id = auth.uid())));

drop policy if exists "send gig messages" on public.gig_messages;
create policy "send gig messages" on public.gig_messages for insert to authenticated
  with check (sender_id = auth.uid() and exists (select 1 from public.gig_threads t
              where t.id = thread_id and (t.client_id = auth.uid() or t.worker_id = auth.uid())));

drop policy if exists "read gig reviews" on public.gig_reviews;
create policy "read gig reviews" on public.gig_reviews for select to authenticated using (true);

drop policy if exists "add gig reviews" on public.gig_reviews;
create policy "add gig reviews" on public.gig_reviews for insert to authenticated with check (from_id = auth.uid());

drop policy if exists "read gig reports" on public.gig_reports;
create policy "read gig reports" on public.gig_reports for select to authenticated
  using (reporter_id = auth.uid() or public.admin_level() >= 1);

drop policy if exists "add gig reports" on public.gig_reports;
create policy "add gig reports" on public.gig_reports for insert to authenticated with check (reporter_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 3. Mami-Koker triggers
-- ---------------------------------------------------------------------------

-- New task: checks, then alerts people who offer that kind of service and
-- people who asked for every task.
create or replace function public.gig_tasks_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare uid uuid := private_gig_guard();
begin
  if (select count(*) from public.gig_tasks where client_id = uid and status = 'open') >= 5 then
    raise exception 'You already have 5 open tasks. Close or cancel one before posting another.';
  end if;
  perform private_gig_scam_check(new.title || ' ' || new.description);
  new.client_id := uid;
  new.client_name := private_name(uid);
  new.status := 'open';
  new.worker_id := null;
  new.offers_count := 0;
  new.done_at := null;
  return new;
end $$;

drop trigger if exists gig_tasks_before_insert on public.gig_tasks;
create trigger gig_tasks_before_insert before insert on public.gig_tasks
  for each row execute function public.gig_tasks_before_insert();

create or replace function public.gig_tasks_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, type, title, body, link)
  select p.id, 'gig', 'New Mami-Koker task: ' || new.title,
         concat_ws(' · ', new.category, nullif(case when new.remote then 'Remote' else new.location end, ''),
                   case when new.budget_sle is null then 'Open to offers' else 'SLE ' || to_char(new.budget_sle, 'FM999,999,999') end),
         '/mami-koker/task/' || new.id
  from public.profiles p
  where p.id <> new.client_id
    and not coalesce(p.suspended, false)
    and (p.gig_alerts or exists (select 1 from public.gig_services s
                                 where s.worker_id = p.id and s.status = 'active' and s.category = new.category));
  return null;
end $$;

drop trigger if exists gig_tasks_after_insert on public.gig_tasks;
create trigger gig_tasks_after_insert after insert on public.gig_tasks
  for each row execute function public.gig_tasks_after_insert();

-- New offer: checks, opens the conversation and tells the client.
create or replace function public.gig_offers_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := private_gig_guard();
  t record;
begin
  select * into t from public.gig_tasks where id = new.task_id;
  if t.id is null then raise exception 'This task is no longer available.'; end if;
  if t.status <> 'open' then raise exception 'This task is no longer taking offers.'; end if;
  if t.client_id = uid then raise exception 'You can''t send an offer on your own task.'; end if;
  if (select count(*) from public.gig_offers where worker_id = uid and created_at > now() - interval '1 day') >= 30 then
    raise exception 'You have sent 30 offers today. Try again tomorrow.';
  end if;
  perform private_gig_scam_check(new.message);
  new.worker_id := uid;
  new.worker_name := private_name(uid);
  new.status := 'sent';
  return new;
end $$;

drop trigger if exists gig_offers_before_insert on public.gig_offers;
create trigger gig_offers_before_insert before insert on public.gig_offers
  for each row execute function public.gig_offers_before_insert();

create or replace function public.gig_offers_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  t record;
  th text;
begin
  select * into t from public.gig_tasks where id = new.task_id;
  update public.gig_tasks set offers_count = offers_count + 1 where id = new.task_id;
  insert into public.gig_threads (topic, title, client_id, worker_id, client_name, worker_name, last_message, last_message_at)
  values ('task:' || t.id, t.title, t.client_id, new.worker_id, t.client_name, new.worker_name,
          left(new.message, 200), now())
  on conflict (topic, client_id, worker_id) do update set last_message = excluded.last_message, last_message_at = now()
  returning id into th;
  insert into public.gig_messages (thread_id, sender_id, body)
  values (th, new.worker_id, format('Offer: SLE %s%s. %s', to_char(new.price_sle, 'FM999,999,999'),
          case when new.days is null then '' else format(', %s day%s', new.days, case when new.days = 1 then '' else 's' end) end,
          new.message));
  perform private_notify(t.client_id, 'gig', 'New offer on your task',
    format('%s offered SLE %s for "%s".', new.worker_name, to_char(new.price_sle, 'FM999,999,999'), t.title),
    '/mami-koker/task/' || t.id);
  return null;
end $$;

drop trigger if exists gig_offers_after_insert on public.gig_offers;
create trigger gig_offers_after_insert after insert on public.gig_offers
  for each row execute function public.gig_offers_after_insert();

-- New service: checks.
create or replace function public.gig_services_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  -- Admins removing a service (gig_admin_remove) skip the owner's checks.
  if tg_op = 'UPDATE' and auth.uid() is distinct from old.worker_id and public.admin_level() >= 2 then
    return new;
  end if;
  uid := private_gig_guard();
  if tg_op = 'INSERT' then
    if (select count(*) from public.gig_services where worker_id = uid and status <> 'removed') >= 10 then
      raise exception 'You can list up to 10 services.';
    end if;
    new.worker_id := uid;
    new.status := 'active';
    new.created_at := now();
  end if;
  perform private_gig_scam_check(new.title || ' ' || new.description);
  new.worker_name := private_name(uid);
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists gig_services_before_write on public.gig_services;
create trigger gig_services_before_write before insert or update on public.gig_services
  for each row execute function public.gig_services_before_write();

-- New message: keep the thread's preview and tell the other person.
create or replace function public.gig_messages_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  th record;
  other uuid;
  sender_name text;
begin
  select * into th from public.gig_threads where id = new.thread_id;
  update public.gig_threads set last_message = left(new.body, 200), last_message_at = new.created_at where id = th.id;
  -- The offer itself already sent an alert.
  if new.body like 'Offer: SLE %' and new.sender_id = th.worker_id
     and th.created_at > now() - interval '5 seconds' then
    return null;
  end if;
  other := case when new.sender_id = th.client_id then th.worker_id else th.client_id end;
  sender_name := case when new.sender_id = th.client_id then th.client_name else th.worker_name end;
  perform private_notify(other, 'gig', 'Message from ' || sender_name, left(new.body, 140), '/mami-koker/chat/' || th.id);
  return null;
end $$;

drop trigger if exists gig_messages_after_insert on public.gig_messages;
create trigger gig_messages_after_insert after insert on public.gig_messages
  for each row execute function public.gig_messages_after_insert();

create or replace function public.gig_messages_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select suspended from public.profiles where id = auth.uid()), false) then
    raise exception 'Your account is suspended.';
  end if;
  perform private_gig_scam_check(new.body);
  new.body := trim(new.body);
  new.created_at := now();
  return new;
end $$;

drop trigger if exists gig_messages_before_insert on public.gig_messages;
create trigger gig_messages_before_insert before insert on public.gig_messages
  for each row execute function public.gig_messages_before_insert();

-- Reviews: only the client and the chosen worker, only after the task is done.
create or replace function public.gig_reviews_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  t record;
begin
  select * into t from public.gig_tasks where id = new.task_id;
  if t.id is null or t.status <> 'done' then raise exception 'You can rate once the task is marked done.'; end if;
  if uid = t.client_id then new.to_id := t.worker_id;
  elsif uid = t.worker_id then new.to_id := t.client_id;
  else raise exception 'Only the client and the worker can rate this task.';
  end if;
  if new.to_id is null then raise exception 'There is no one to rate on this task.'; end if;
  new.from_id := uid;
  new.from_name := private_name(uid);
  return new;
end $$;

drop trigger if exists gig_reviews_before_insert on public.gig_reviews;
create trigger gig_reviews_before_insert before insert on public.gig_reviews
  for each row execute function public.gig_reviews_before_insert();

create or replace function public.gig_reviews_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform private_notify(new.to_id, 'gig', 'You were rated ' || new.rating || ' out of 5',
    format('%s rated you for a Mami-Koker task.', new.from_name), '/mami-koker/user/' || new.to_id);
  return null;
end $$;

drop trigger if exists gig_reviews_after_insert on public.gig_reviews;
create trigger gig_reviews_after_insert after insert on public.gig_reviews
  for each row execute function public.gig_reviews_after_insert();

create or replace function public.gig_reports_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, type, title, body, link)
  select a.user_id, 'gigAdmin', 'Mami-Koker report', format('%s: %s', new.title, left(new.reason, 120)), '/admin/mami-koker'
  from public.admins a where a.role in ('owner', 'admin', 'moderator');
  return null;
end $$;

drop trigger if exists gig_reports_after_insert on public.gig_reports;
create trigger gig_reports_after_insert after insert on public.gig_reports
  for each row execute function public.gig_reports_after_insert();

-- ---------------------------------------------------------------------------
-- 4. Mami-Koker actions
-- ---------------------------------------------------------------------------

-- The client picks an offer: the task is assigned, other offers are declined.
create or replace function public.gig_accept_offer(p_offer text) returns void
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := private_gig_guard();
  o record;
  t record;
  d record;
begin
  select * into o from public.gig_offers where id = p_offer;
  if o.id is null then raise exception 'Offer not found.'; end if;
  select * into t from public.gig_tasks where id = o.task_id for update;
  if t.client_id <> uid then raise exception 'Only the person who posted the task can choose an offer.'; end if;
  if t.status <> 'open' then raise exception 'This task already has a worker.'; end if;
  if o.status <> 'sent' then raise exception 'This offer was withdrawn.'; end if;

  update public.gig_offers set status = 'accepted' where id = o.id;
  update public.gig_tasks set status = 'assigned', worker_id = o.worker_id where id = t.id;
  perform private_notify(o.worker_id, 'gig', 'Your offer was accepted',
    format('%s chose you for "%s". Agree the details in the chat.', t.client_name, t.title), '/mami-koker/task/' || t.id);
  for d in select * from public.gig_offers where task_id = t.id and status = 'sent' and id <> o.id loop
    update public.gig_offers set status = 'declined' where id = d.id;
    perform private_notify(d.worker_id, 'gig', 'Task filled', format('"%s" went to someone else. Thank you for your offer.', t.title),
      '/mami-koker/task/' || t.id);
  end loop;
end $$;

create or replace function public.gig_decline_offer(p_offer text) returns void
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := private_gig_guard();
  o record;
begin
  select o2.*, t.client_id, t.title into o from public.gig_offers o2 join public.gig_tasks t on t.id = o2.task_id where o2.id = p_offer;
  if o.id is null then raise exception 'Offer not found.'; end if;
  if o.client_id <> uid then raise exception 'Only the person who posted the task can decline an offer.'; end if;
  if o.status <> 'sent' then return; end if;
  update public.gig_offers set status = 'declined' where id = p_offer;
  perform private_notify(o.worker_id, 'gig', 'Offer declined', format('Your offer for "%s" was not chosen.', o.title),
    '/mami-koker/task/' || o.task_id);
end $$;

create or replace function public.gig_withdraw_offer(p_offer text) returns void
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  o record;
begin
  select * into o from public.gig_offers where id = p_offer;
  if o.id is null or o.worker_id <> uid then raise exception 'Offer not found.'; end if;
  if o.status = 'accepted' then raise exception 'This offer was accepted. Message the client if you can no longer do the task.'; end if;
  update public.gig_offers set status = 'withdrawn' where id = p_offer;
end $$;

-- The client cancels a task, marks it done, or (when the worker can't do it) reopens it.
create or replace function public.gig_set_task_status(p_task text, p_status text) returns void
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  t record;
begin
  select * into t from public.gig_tasks where id = p_task for update;
  if t.id is null then raise exception 'Task not found.'; end if;
  if t.client_id <> uid then raise exception 'Only the person who posted the task can change it.'; end if;
  if p_status = 'cancelled' and t.status in ('open', 'assigned') then
    update public.gig_tasks set status = 'cancelled' where id = p_task;
    if t.worker_id is not null then
      perform private_notify(t.worker_id, 'gig', 'Task cancelled', format('%s cancelled "%s".', t.client_name, t.title),
        '/mami-koker/task/' || t.id);
    end if;
  elsif p_status = 'done' and t.status = 'assigned' then
    update public.gig_tasks set status = 'done', done_at = now() where id = p_task;
    perform private_notify(t.worker_id, 'gig', 'Task marked done',
      format('%s marked "%s" as done. Rate them on the task page.', t.client_name, t.title), '/mami-koker/task/' || t.id);
  elsif p_status = 'open' and t.status = 'assigned' then
    update public.gig_offers set status = 'declined' where task_id = p_task and status = 'accepted';
    update public.gig_tasks set status = 'open', worker_id = null where id = p_task;
    perform private_notify(t.worker_id, 'gig', 'Task reopened', format('%s reopened "%s" for new offers.', t.client_name, t.title),
      '/mami-koker/task/' || t.id);
  else
    raise exception 'This task can''t be changed that way.';
  end if;
end $$;

-- Message a worker about one of their services (opens or reuses the chat).
create or replace function public.gig_contact_service(p_service text) returns text
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := private_gig_guard();
  s record;
  th text;
begin
  select * into s from public.gig_services where id = p_service and status = 'active';
  if s.id is null then raise exception 'This service is no longer available.'; end if;
  if s.worker_id = uid then raise exception 'This is your own service.'; end if;
  insert into public.gig_threads (topic, title, client_id, worker_id, client_name, worker_name, last_message_at)
  values ('service:' || s.id, s.title, uid, s.worker_id, private_name(uid), s.worker_name, now())
  on conflict (topic, client_id, worker_id) do update set title = excluded.title
  returning id into th;
  return th;
end $$;

-- A person's Mami-Koker record: rating, reviews and tasks completed.
create or replace function public.gig_user_summary(p_user uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'user_id', p_user,
    'name', private_name(p_user),
    'location', coalesce((select data->>'location' from public.profiles where id = p_user), ''),
    'headline', coalesce((select data->>'headline' from public.profiles where id = p_user), ''),
    'rating', (select round(avg(rating)::numeric, 1) from public.gig_reviews where to_id = p_user),
    'reviews', (select count(*) from public.gig_reviews where to_id = p_user),
    'done_as_worker', (select count(*) from public.gig_tasks where worker_id = p_user and status = 'done'),
    'done_as_client', (select count(*) from public.gig_tasks where client_id = p_user and status = 'done'),
    'member_since', (select created_at from public.profiles where id = p_user));
$$;

-- Admins remove a task or service (the owner is told why) and close reports.
create or replace function public.gig_admin_remove(p_kind text, p_id text, p_reason text default '') returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if public.admin_level() < 2 then raise exception 'Only moderators and admins can remove Mami-Koker posts.'; end if;
  if p_kind = 'task' then
    update public.gig_tasks set status = 'removed' where id = p_id returning client_id as owner, title into r;
  elsif p_kind = 'service' then
    update public.gig_services set status = 'removed' where id = p_id returning worker_id as owner, title into r;
  else
    raise exception 'Unknown kind %', p_kind;
  end if;
  if r.owner is null then raise exception 'Not found.'; end if;
  perform private_notify(r.owner, 'gig', 'Mami-Koker post removed',
    format('"%s" was removed by the Vocation SL team.%s', r.title, case when coalesce(p_reason, '') = '' then '' else ' ' || p_reason end),
    '/mami-koker');
  update public.gig_reports set status = 'resolved' where target_id = p_id and status = 'open';
end $$;

create or replace function public.gig_admin_resolve_report(p_id text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.admin_level() < 2 then raise exception 'Only moderators and admins can close reports.'; end if;
  update public.gig_reports set status = 'resolved' where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Phone and browser alerts open the right page
-- ---------------------------------------------------------------------------

create or replace function public.push_on_notification() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare
  fn_url text;
  secret text;
  prefs  jsonb;
  route  text := '/alerts';
  app_owner uuid;
begin
  select value into fn_url from private.push_config where key = 'function_url';
  select value into secret from private.push_config where key = 'webhook_secret';
  if fn_url is null or secret is null then return null; end if;
  if not exists (select 1 from public.push_tokens where user_id = new.user_id) then return null; end if;

  -- Respect the user's notification settings.
  select data->'notification_preferences' into prefs from public.profiles where id = new.user_id;
  if coalesce((prefs->>'push_enabled')::boolean, true) = false then return null; end if;
  if coalesce((prefs->'enabled'->>new.type)::boolean, true) = false then return null; end if;

  if new.link is not null and new.link like '/%' then
    route := new.link;
  elsif new.type = 'support' then
    route := '/support';
  elsif new.type = 'supportAdmin' then
    route := '/admin/support';
  elsif new.type = 'digest' then
    route := '/admin/digest';
  elsif new.type = 'invoice' then
    route := '/employer/invoices';
  elsif new.type = 'reviewAdmin' then
    route := case when new.job_id is not null then '/admin/jobs' else '/admin/employers' end;
  elsif new.type = 'review' then
    route := case when new.job_id is not null then '/employer/jobs' else '/employer/company' end;
  elsif new.application_id is not null then
    -- Employers go to the candidate; job seekers go to their alerts.
    select user_id into app_owner from public.applications where id = new.application_id;
    if app_owner is distinct from new.user_id then route := '/employer/candidates/' || new.application_id; end if;
  elsif new.job_id is not null and new.type in ('savedSearch', 'invite', 'newMatch') then
    route := '/job/' || new.job_id;
  end if;

  perform net.http_post(
    url := fn_url,
    body := jsonb_build_object(
      'user_id', new.user_id, 'title', new.title, 'body', new.body, 'type', new.type,
      'notification_id', new.id, 'application_id', new.application_id, 'job_id', new.job_id, 'route', route),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', secret),
    timeout_milliseconds := 5000
  );
  return null;
exception when others then
  return null;
end $$;

notify pgrst, 'reload schema';

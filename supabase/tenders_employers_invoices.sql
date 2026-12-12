-- Vocation SL — tenders by employers (invoiced) and alerts on by default.
-- Run after tenders_and_mami_koker.sql. Safe to re-run.
--
--   * Only employers (members of a company) and admins can post tenders.
--   * An employer's tender is invoiced when it goes live, with the same rules as a
--     job post: free-posting employers and the launch offer get a SLE 0 invoice;
--     everyone else gets a draft at the posting price for an admin to issue.
--     Admins' own tenders are not invoiced.
--   * Tender alerts and Mami-Koker task alerts are on for everyone (users can
--     switch them off in Notification settings).

-- 1. Alerts on by default, and on for everyone now.
alter table public.profiles alter column tender_alerts set default true;
alter table public.profiles alter column gig_alerts set default true;
update public.profiles set tender_alerts = true, gig_alerts = true where not tender_alerts or not gig_alerts;

-- 2. Which company a tender belongs to; invoices can be for a tender.
alter table public.tenders add column if not exists company_id text references public.companies(id) on delete set null;
alter table public.invoices add column if not exists tender_id text references public.tenders(id) on delete set null;
create unique index if not exists invoices_one_per_tender on public.invoices (tender_id)
  where tender_id is not null and status <> 'void';

-- The caller's company (the one they own first), or null.
create or replace function private_my_company() returns text
language sql stable security definer set search_path = public as $$
  select m.company_id from public.company_members m
  left join public.companies c on c.id = m.company_id
  where m.user_id = auth.uid()
  order by (c.owner_id = auth.uid()) desc nulls last
  limit 1;
$$;
revoke all on function private_my_company() from public, anon;
grant execute on function private_my_company() to authenticated;

-- 3. Settings now also say whether the caller can post tenders and what it costs.
create or replace function public.my_market_settings() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  p record;
  cid text := private_my_company();
  cname text;
  lo jsonb;
  free_n int;
  until_d date;
  used int := 0;
  price numeric;
  free_cos jsonb;
begin
  select tender_alerts, gig_alerts, gig_terms_at into p from public.profiles where id = auth.uid();
  select name into cname from public.companies where id = cid;
  select value into lo from public.platform_settings where key = 'launch_offer';
  free_n := coalesce((lo->>'free_posts')::int, 0);
  until_d := coalesce((lo->>'until')::date, date '2000-01-01');
  select coalesce((value#>>'{}')::numeric, 0) into price from public.platform_settings where key = 'posting_price';
  select coalesce(value, '[]') into free_cos from public.platform_settings where key = 'free_posting_companies';
  if cid is not null then
    select count(*) into used from public.invoices where company_id = cid and launch_free and status <> 'void';
  end if;
  return jsonb_build_object(
    'tender_alerts', coalesce(p.tender_alerts, true),
    'gig_alerts', coalesce(p.gig_alerts, true),
    'gig_terms_at', p.gig_terms_at,
    'tender_admin', public.admin_level() >= 2,
    'tender_company', cname,
    'tender_price', coalesce(price, 0),
    'tender_free', cid is not null and ((jsonb_typeof(free_cos) = 'array' and free_cos ? cid)
                                        or (current_date <= until_d and used < free_n)),
    'free_posts_left', case when current_date <= until_d then greatest(free_n - used, 0) else 0 end);
end $$;

-- 4. Only employers and admins can post; the tender is tied to the employer's company.
drop policy if exists "submit tenders" on public.tenders;
create policy "submit tenders" on public.tenders for insert to authenticated
  with check (posted_by = auth.uid() and (public.admin_level() >= 2 or private_my_company() is not null));

create or replace function public.tenders_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select suspended from public.profiles where id = auth.uid()), false) then
    raise exception 'Your account is suspended.';
  end if;
  if public.admin_level() < 2 then
    new.company_id := private_my_company();
    if new.company_id is null then
      raise exception 'Only employers can post tenders. Create your employer account first.';
    end if;
  else
    new.company_id := null; -- admins post for others: not invoiced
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

-- 5. The invoice: same rules and price as a job post.
create or replace function public.invoice_for_tender(t public.tenders) returns void
language plpgsql security definer set search_path = public as $$
declare
  c record;
  lo jsonb;
  free_n int;
  until_d date;
  used int;
  price numeric;
  free_cos jsonb;
  addr text;
  what text := 'Tender listing on Vocation SL (until the closing date)';
begin
  if t.company_id is null then return; end if;
  if exists (select 1 from public.invoices where tender_id = t.id and status <> 'void') then return; end if;
  select * into c from public.companies where id = t.company_id;
  if c.id is null then return; end if;
  addr := concat_ws(', ', nullif(c.address, ''), nullif(c.location, ''));
  select value into lo from public.platform_settings where key = 'launch_offer';
  free_n := coalesce((lo->>'free_posts')::int, 0);
  until_d := coalesce((lo->>'until')::date, date '2000-01-01');
  select coalesce((value#>>'{}')::numeric, 0) into price from public.platform_settings where key = 'posting_price';
  select coalesce(value, '[]') into free_cos from public.platform_settings where key = 'free_posting_companies';
  select count(*) into used from public.invoices where company_id = c.id and launch_free and status <> 'void';

  if jsonb_typeof(free_cos) = 'array' and free_cos ? c.id then
    insert into public.invoices (tender_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, status, payment_method, notes, created_by)
    values (t.id, c.id, 'Tender: ' || t.title, what, c.name, coalesce(c.email, ''), addr,
            0, 'paid', 'Free posting', 'Free posting: this employer posts free on Vocation SL', null);
  elsif current_date <= until_d and used < free_n then
    insert into public.invoices (tender_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, launch_free, status, payment_method, notes, created_by)
    values (t.id, c.id, 'Tender: ' || t.title, what, c.name, coalesce(c.email, ''), addr,
            0, true, 'paid', 'Launch offer',
            format('Free posting %s of %s (launch offer until %s)', used + 1, free_n, to_char(until_d, 'DD Mon YYYY')), null);
  else
    insert into public.invoices (tender_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, created_by)
    values (t.id, c.id, 'Tender: ' || t.title, what, c.name, coalesce(c.email, ''), addr, coalesce(price, 0), null);
  end if;
end $$;
revoke all on function public.invoice_for_tender(public.tenders) from public, anon, authenticated;

create or replace function public.tenders_invoice_on_publish() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published') then
    perform public.invoice_for_tender(new);
  end if;
  return null;
end $$;

drop trigger if exists tenders_invoice_on_publish on public.tenders;
create trigger tenders_invoice_on_publish after insert or update of status on public.tenders
  for each row execute function public.tenders_invoice_on_publish();

-- Alert text: everyone gets tender alerts now (a setting, not a page switch).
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

notify pgrst, 'reload schema';

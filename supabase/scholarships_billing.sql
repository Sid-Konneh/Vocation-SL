-- Vocation SL — scholarships are billed like tenders and job posts.
-- Run after scholarships.sql. Safe to re-run.
--
--   * An organisation's scholarship is invoiced when it goes live: free-posting
--     employers and the launch offer get a SLE 0 invoice; everyone else gets a
--     draft at the posting price for an admin to issue.
--   * Admins' own scholarships are not invoiced. Mami-Koker stays free.

alter table public.invoices add column if not exists scholarship_id text references public.scholarships(id) on delete set null;
create unique index if not exists invoices_one_per_scholarship on public.invoices (scholarship_id)
  where scholarship_id is not null and status <> 'void';

create or replace function public.invoice_for_scholarship(s public.scholarships) returns void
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
  what text := 'Scholarship listing on Vocation SL (until the closing date)';
begin
  if s.company_id is null then return; end if;
  if exists (select 1 from public.invoices where scholarship_id = s.id and status <> 'void') then return; end if;
  select * into c from public.companies where id = s.company_id;
  if c.id is null then return; end if;
  addr := concat_ws(', ', nullif(c.address, ''), nullif(c.location, ''));
  select value into lo from public.platform_settings where key = 'launch_offer';
  free_n := coalesce((lo->>'free_posts')::int, 0);
  until_d := coalesce((lo->>'until')::date, date '2000-01-01');
  select coalesce((value#>>'{}')::numeric, 0) into price from public.platform_settings where key = 'posting_price';
  select coalesce(value, '[]') into free_cos from public.platform_settings where key = 'free_posting_companies';
  select count(*) into used from public.invoices where company_id = c.id and launch_free and status <> 'void';

  if jsonb_typeof(free_cos) = 'array' and free_cos ? c.id then
    insert into public.invoices (scholarship_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, status, payment_method, notes, created_by)
    values (s.id, c.id, 'Scholarship: ' || s.title, what, c.name, coalesce(c.email, ''), addr,
            0, 'paid', 'Free posting', 'Free posting: this employer posts free on Vocation SL', null);
  elsif current_date <= until_d and used < free_n then
    insert into public.invoices (scholarship_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, launch_free, status, payment_method, notes, created_by)
    values (s.id, c.id, 'Scholarship: ' || s.title, what, c.name, coalesce(c.email, ''), addr,
            0, true, 'paid', 'Launch offer',
            format('Free posting %s of %s (launch offer until %s)', used + 1, free_n, to_char(until_d, 'DD Mon YYYY')), null);
  else
    insert into public.invoices (scholarship_id, company_id, job_title, description, bill_to_name, bill_to_email, bill_to_address,
                                 unit_price, created_by)
    values (s.id, c.id, 'Scholarship: ' || s.title, what, c.name, coalesce(c.email, ''), addr, coalesce(price, 0), null);
  end if;
end $$;
revoke all on function public.invoice_for_scholarship(public.scholarships) from public, anon, authenticated;

create or replace function public.scholarships_invoice_on_publish() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published') then
    perform public.invoice_for_scholarship(new);
  end if;
  return null;
end $$;

drop trigger if exists scholarships_invoice_on_publish on public.scholarships;
create trigger scholarships_invoice_on_publish after insert or update of status on public.scholarships
  for each row execute function public.scholarships_invoice_on_publish();

-- Settings also say what posting costs, so the form can show it before posting.
create or replace function public.my_scholarship_settings() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  cid text := private_my_company();
  lo jsonb;
  free_n int;
  until_d date;
  used int := 0;
  price numeric;
  free_cos jsonb;
begin
  select value into lo from public.platform_settings where key = 'launch_offer';
  free_n := coalesce((lo->>'free_posts')::int, 0);
  until_d := coalesce((lo->>'until')::date, date '2000-01-01');
  select coalesce((value#>>'{}')::numeric, 0) into price from public.platform_settings where key = 'posting_price';
  select coalesce(value, '[]') into free_cos from public.platform_settings where key = 'free_posting_companies';
  if cid is not null then
    select count(*) into used from public.invoices where company_id = cid and launch_free and status <> 'void';
  end if;
  return jsonb_build_object(
    'alerts', coalesce((select scholarship_alerts from public.profiles where id = auth.uid()), true),
    'admin', public.admin_level() >= 2,
    'company', (select name from public.companies where id = cid),
    'price', coalesce(price, 0),
    'free', cid is not null and ((jsonb_typeof(free_cos) = 'array' and free_cos ? cid)
                                 or (current_date <= until_d and used < free_n)),
    'free_posts_left', case when current_date <= until_d then greatest(free_n - used, 0) else 0 end);
end $$;

notify pgrst, 'reload schema';

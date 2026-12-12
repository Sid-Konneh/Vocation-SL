-- Admin → Analytics: Mami-Koker (tasks, offers, services, chats, messages,
-- reviews, reports) and Tenders. Read-only; admins only. Additive.

create or replace function public.admin_market_analytics() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if public.admin_level() < 1 then raise exception 'Admins only'; end if;

  select jsonb_build_object(
    'generated_at', now(),

    'mami_koker', jsonb_build_object(
      'rules_accepted', (select count(*) from public.profiles where gig_terms_at is not null),
      'rules_accepted_7d', (select count(*) from public.profiles where gig_terms_at > now() - interval '7 days'),
      'alerts_on', (select count(*) from public.profiles where gig_alerts and not coalesce(suspended, false)),

      'tasks', (select jsonb_build_object(
          'total', count(*) filter (where status <> 'removed'),
          'new_7d', count(*) filter (where created_at > now() - interval '7 days'),
          'new_30d', count(*) filter (where created_at > now() - interval '30 days'),
          'open', count(*) filter (where status = 'open'),
          'assigned', count(*) filter (where status = 'assigned'),
          'done', count(*) filter (where status = 'done'),
          'cancelled', count(*) filter (where status = 'cancelled'),
          'removed', count(*) filter (where status = 'removed'),
          'with_offers', count(*) filter (where offers_count > 0 and status <> 'removed'),
          'open_no_offers', count(*) filter (where status = 'open' and offers_count = 0),
          'open_no_offers_3d', count(*) filter (where status = 'open' and offers_count = 0 and created_at < now() - interval '3 days'),
          'clients', count(distinct client_id) filter (where status <> 'removed'),
          'with_files', count(*) filter (where jsonb_array_length(attachments) > 0 and status <> 'removed'),
          'with_budget', count(*) filter (where budget_sle is not null and status <> 'removed'),
          'open_budget_total', coalesce(sum(budget_sle) filter (where status = 'open'), 0),
          'median_budget', percentile_cont(0.5) within group (order by budget_sle) filter (where budget_sle is not null and status <> 'removed'),
          'median_hours_to_done', percentile_cont(0.5) within group (order by extract(epoch from done_at - created_at) / 3600) filter (where status = 'done' and done_at is not null))
        from public.gig_tasks),

      'offers', (select jsonb_build_object(
          'total', count(*),
          'new_7d', count(*) filter (where o.created_at > now() - interval '7 days'),
          'sent', count(*) filter (where o.status = 'sent'),
          'accepted', count(*) filter (where o.status = 'accepted'),
          'declined', count(*) filter (where o.status = 'declined'),
          'withdrawn', count(*) filter (where o.status = 'withdrawn'),
          'workers', count(distinct o.worker_id),
          'median_price', percentile_cont(0.5) within group (order by o.price_sle),
          'accepted_value', coalesce(sum(o.price_sle) filter (where o.status = 'accepted'), 0))
        from public.gig_offers o),
      'median_hours_to_first_offer', (select percentile_cont(0.5) within group (order by h) from (
          select extract(epoch from min(o.created_at) - t.created_at) / 3600 h
          from public.gig_tasks t join public.gig_offers o on o.task_id = t.id group by t.id, t.created_at) x),

      'services', (select jsonb_build_object(
          'total', count(*) filter (where status <> 'removed'),
          'active', count(*) filter (where status = 'active'),
          'paused', count(*) filter (where status = 'paused'),
          'removed', count(*) filter (where status = 'removed'),
          'new_7d', count(*) filter (where created_at > now() - interval '7 days'),
          'workers', count(distinct worker_id) filter (where status = 'active'),
          'with_price', count(*) filter (where price_sle is not null and status = 'active'),
          'with_files', count(*) filter (where jsonb_array_length(attachments) > 0 and status = 'active'))
        from public.gig_services),

      'chats', (select jsonb_build_object(
          'threads', count(*),
          'new_7d', count(*) filter (where t.created_at > now() - interval '7 days'),
          'about_tasks', count(*) filter (where t.topic like 'task:%'),
          'about_services', count(*) filter (where t.topic like 'service:%'),
          'two_way', count(*) filter (where exists (select 1 from public.gig_messages m where m.thread_id = t.id and m.sender_id = t.client_id)
                                         and exists (select 1 from public.gig_messages m where m.thread_id = t.id and m.sender_id = t.worker_id)),
          'active_7d', count(*) filter (where t.last_message_at > now() - interval '7 days'))
        from public.gig_threads t),

      'messages', (select jsonb_build_object(
          'total', count(*),
          'last_7d', count(*) filter (where created_at > now() - interval '7 days'),
          'last_30d', count(*) filter (where created_at > now() - interval '30 days'),
          'senders', count(distinct sender_id),
          'photos', count(*) filter (where attachments @> '[{"kind":"image"}]'),
          'voice_notes', count(*) filter (where attachments @> '[{"kind":"audio"}]'),
          'pdfs', count(*) filter (where attachments @> '[{"kind":"pdf"}]'))
        from public.gig_messages),

      'reviews', (select jsonb_build_object('total', count(*), 'average', round(avg(rating)::numeric, 1),
          'low', count(*) filter (where rating <= 2)) from public.gig_reviews),
      'reports', (select jsonb_build_object('open', count(*) filter (where status = 'open'),
          'resolved', count(*) filter (where status = 'resolved')) from public.gig_reports),
      'alerts_sent_30d', (select count(*) from public.notifications where type like 'gig%' and created_at > now() - interval '30 days'),

      'categories', (select coalesce(jsonb_agg(c order by c.tasks + c.services desc, c.category), '[]') from (
          select k.category,
                 (select count(*) from public.gig_tasks t where t.category = k.category and t.status <> 'removed') tasks,
                 (select count(*) from public.gig_tasks t where t.category = k.category and t.status = 'open') open_tasks,
                 (select count(*) from public.gig_tasks t where t.category = k.category and t.status = 'done') done,
                 (select count(*) from public.gig_offers o join public.gig_tasks t on t.id = o.task_id where t.category = k.category) offers,
                 (select count(*) from public.gig_services s where s.category = k.category and s.status = 'active') services
          from (select category from public.gig_tasks union select category from public.gig_services) k) c),

      'places', (select coalesce(jsonb_agg(p order by p.tasks + p.services desc), '[]') from (
          select place, count(*) filter (where src = 't') tasks, count(*) filter (where src = 's') services from (
            select coalesce(nullif(trim(split_part(location, ',', 1)), ''), case when remote then 'Remote' else '(not set)' end) place, 't' src
              from public.gig_tasks where status <> 'removed'
            union all
            select coalesce(nullif(trim(split_part(location, ',', 1)), ''), case when remote then 'Remote' else '(not set)' end), 's'
              from public.gig_services where status = 'active') x
          group by place order by count(*) desc limit 12) p),

      'recent_tasks', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
          select title, category, status, client_name, budget_sle, offers_count, location, created_at
          from public.gig_tasks order by created_at desc limit 25) x),
      'recent_services', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
          select title, category, status, worker_name, price_sle, price_unit, location, created_at,
                 (select count(*) from public.gig_threads t where t.topic = 'service:' || s.id) chats
          from public.gig_services s order by created_at desc limit 25) x)
    ),

    'tenders', (select jsonb_build_object(
        'alerts_on', (select count(*) from public.profiles where tender_alerts and not coalesce(suspended, false)),
        'alerts_sent_30d', (select count(*) from public.notifications where type = 'tender' and created_at > now() - interval '30 days'),
        'total', count(*) filter (where status <> 'removed'),
        'new_7d', count(*) filter (where created_at > now() - interval '7 days'),
        'new_30d', count(*) filter (where created_at > now() - interval '30 days'),
        'pending', count(*) filter (where status = 'pending'),
        'live', count(*) filter (where status = 'published' and deadline > now()),
        'closed', count(*) filter (where status = 'published' and deadline <= now()),
        'closing_7d', count(*) filter (where status = 'published' and deadline > now() and deadline < now() + interval '7 days'),
        'rejected', count(*) filter (where status = 'rejected'),
        'removed', count(*) filter (where status = 'removed'),
        'from_employers', count(*) filter (where company_id is not null and status <> 'removed'),
        'from_admins', count(*) filter (where company_id is null and status <> 'removed'),
        'issuers', count(distinct lower(trim(issuer))) filter (where status = 'published'),
        'with_document', count(*) filter (where document_url <> '' and status <> 'removed'),
        'by_category', (select coalesce(jsonb_object_agg(category, n), '{}') from (
            select category, count(*) n from public.tenders where status <> 'removed' group by category) c),
        'invoices', (select jsonb_build_object(
            'count', count(*), 'free', count(*) filter (where total = 0),
            'paid_total', coalesce(sum(total) filter (where status = 'paid'), 0),
            'unpaid_total', coalesce(sum(total) filter (where status = 'issued'), 0))
          from public.invoices where tender_id is not null and status <> 'void'),
        'list', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]') from (
            select t.title, t.issuer, t.category, t.status, t.deadline, t.created_at, t.poster_name,
                   co.name company, (t.document_url <> '') has_document
            from public.tenders t left join public.companies co on co.id = t.company_id
            order by t.created_at desc limit 25) x))
      from public.tenders),

    'weekly', (select coalesce(jsonb_agg(w order by w.week), '[]') from (
        select wk::date week,
          (select count(*) from public.gig_tasks where created_at >= wk and created_at < wk + interval '7 days') tasks,
          (select count(*) from public.gig_offers where created_at >= wk and created_at < wk + interval '7 days') offers,
          (select count(*) from public.gig_tasks where done_at >= wk and done_at < wk + interval '7 days') done,
          (select count(*) from public.gig_services where created_at >= wk and created_at < wk + interval '7 days') services,
          (select count(*) from public.gig_messages where created_at >= wk and created_at < wk + interval '7 days') messages,
          (select count(*) from public.tenders where created_at >= wk and created_at < wk + interval '7 days') tenders
        from generate_series(date_trunc('week', now()) - interval '11 weeks', date_trunc('week', now()), interval '1 week') wk) w)
  ) into r;
  return r;
end $$;

revoke all on function public.admin_market_analytics() from public, anon;
grant execute on function public.admin_market_analytics() to authenticated;

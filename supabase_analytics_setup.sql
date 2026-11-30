-- MH Fashion Analytics — 7-day professional dashboard
-- Run this once in Supabase SQL Editor.

create table if not exists public.site_visits (
  id uuid primary key default gen_random_uuid(),
  visitor_id text not null,
  session_id text not null,
  path text not null default '/',
  referrer text not null default '',
  device_type text not null default 'desktop',
  created_at timestamptz not null default now()
);

create index if not exists site_visits_created_at_idx on public.site_visits(created_at desc);
create index if not exists site_visits_visitor_id_idx on public.site_visits(visitor_id);

alter table public.site_visits enable row level security;

drop policy if exists "Public can record visits" on public.site_visits;
create policy "Public can record visits"
on public.site_visits for insert
to anon, authenticated
with check (char_length(visitor_id) between 8 and 100 and char_length(session_id) between 8 and 100);

drop policy if exists "Admins can read analytics" on public.site_visits;
create policy "Admins can read analytics"
on public.site_visits for select
to authenticated
using (public.is_school_admin());

-- Automatically keep only the latest 7 days of visitor records.
create or replace function public.cleanup_old_site_visits()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.site_visits where created_at < now() - interval '7 days';
  return new;
end;
$$;

drop trigger if exists site_visits_7_day_cleanup on public.site_visits;
create trigger site_visits_7_day_cleanup
after insert on public.site_visits
for each row execute function public.cleanup_old_site_visits();

-- Admin-only RPC used by the dashboard. This avoids client-side RLS issues
-- while still requiring the same admin check used by the admin login.
drop function if exists public.get_store_analytics(integer);
create or replace function public.get_store_analytics(p_days integer default 7)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  days integer := greatest(1, least(coalesce(p_days,7), 7));
  result jsonb;
begin
  if not public.is_school_admin() then
    raise exception 'Admin access required';
  end if;

  select jsonb_build_object(
    'visits', coalesce((select jsonb_agg(v order by v.created_at desc) from (
      select visitor_id, session_id, device_type, created_at, path, referrer
      from public.site_visits
      where created_at >= now() - make_interval(days => days)
      order by created_at desc
      limit 10000
    ) v), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(o order by o.created_at desc) from (
      select total, created_at, status
      from public.orders
      where created_at >= now() - make_interval(days => days)
        and coalesce(status,'') <> 'বাতিল'
      order by created_at desc
      limit 1000
    ) o), '[]'::jsonb)
  ) into result;

  return result;
end;
$$;

revoke all on function public.get_store_analytics(integer) from public;
grant execute on function public.get_store_analytics(integer) to authenticated;


-- Daily cap for the Google Maps search (Supabase function "places"), so Poodies stays inside Google's
-- free monthly usage: at most 300 suggestion requests and 300 picked places a day (about 9,000 a month,
-- under the 10,000 free of each). When a cap is reached the page falls back to the places on Poodies.
create table if not exists public.places_usage (
  day date not null default current_date,
  kind text not null check (kind in ('suggest', 'details')),
  calls integer not null default 0,
  primary key (day, kind)
);
alter table public.places_usage enable row level security;
revoke all on public.places_usage from anon, authenticated;

-- Count one call and say whether it is still under the day's cap. Only the function (service role) calls it.
create or replace function public.places_take(p_kind text, p_cap integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  insert into public.places_usage (day, kind, calls) values (current_date, p_kind, 1)
  on conflict (day, kind) do update set calls = public.places_usage.calls + 1
  returning calls into n;
  return n <= p_cap;
end $$;
revoke execute on function public.places_take(text, integer) from public, anon, authenticated;
grant execute on function public.places_take(text, integer) to service_role;

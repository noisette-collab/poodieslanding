-- Accounts for bars and restaurants (page /locales).
--  * Someone from a place logs in with a normal Poodies account and asks to manage the place
--    (table establishment_claims). An admin confirms or rejects each request in /admin.
--  * Once confirmed they see the place's published ratings and can reply to each one, or to all of them
--    in general. Replies still go through establishment_replies: an admin approves each one before it shows.
--  * bathroom_raters also returns the reply to each rating; bathroom_reply keeps returning the general one.
-- Run once in Supabase → SQL Editor for the poodies project.

-- ---- Requests to manage a place ------------------------------------------------------------
create table if not exists public.establishment_claims (
  id bigint generated always as identity primary key,
  bathroom_id bigint not null references public.bathrooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  contact_name text not null check (char_length(contact_name) between 2 and 80),
  contact_role text not null check (char_length(contact_role) between 2 and 60),
  contact_email text not null check (char_length(contact_email) <= 200),
  contact_phone text not null check (char_length(contact_phone) between 6 and 30),
  note text check (char_length(note) <= 500),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reject_reason text check (char_length(reject_reason) <= 300),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  unique (user_id, bathroom_id)
);
create index if not exists establishment_claims_bathroom_idx on public.establishment_claims (bathroom_id);
alter table public.establishment_claims enable row level security;
-- People reach their own requests only through the functions below; admins read and review them.
revoke all on public.establishment_claims from anon, authenticated;
grant select, update (status, reject_reason, reviewed_at) on public.establishment_claims to authenticated;
drop policy if exists "Admins read claims" on public.establishment_claims;
create policy "Admins read claims" on public.establishment_claims for select to authenticated using ((select public.is_admin()));
drop policy if exists "Admins review claims" on public.establishment_claims;
create policy "Admins review claims" on public.establishment_claims for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- true when the signed-in user is confirmed for the place.
create or replace function public.manages_establishment(p_bathroom_id bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.establishment_claims c
    where c.bathroom_id = p_bathroom_id and c.user_id = (select auth.uid()) and c.status = 'approved');
$$;
revoke execute on function public.manages_establishment(bigint) from public, anon, authenticated;

-- Ask to manage a place. A rejected request can be sent again. At most 5 waiting and 10 a day per person.
create or replace function public.claim_establishment(p_bathroom_id bigint, p_name text, p_role text, p_phone text, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare me uuid := (select auth.uid());
begin
  if me is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if not exists (select 1 from public.bathrooms b where b.id = p_bathroom_id and b.published) then
    raise exception 'bathroom not found' using errcode = 'P0002';
  end if;
  if (select count(*) from public.establishment_claims c where c.user_id = me and c.status = 'pending') >= 5
     or (select count(*) from public.establishment_claims c where c.user_id = me and c.created_at > now() - interval '1 day') >= 10 then
    raise exception 'too many requests' using errcode = 'PT429';
  end if;
  -- A new row (not an update), so an admin who has the old request open can't confirm data they haven't seen.
  delete from public.establishment_claims c where c.user_id = me and c.bathroom_id = p_bathroom_id and c.status = 'rejected';
  insert into public.establishment_claims (bathroom_id, user_id, contact_name, contact_role, contact_email, contact_phone, note)
  values (p_bathroom_id, me, btrim(p_name), btrim(p_role), (select lower(u.email) from auth.users u where u.id = me),
    btrim(p_phone), nullif(btrim(p_note), ''));
end $$;
revoke execute on function public.claim_establishment(bigint, text, text, text, text) from public, anon;
grant execute on function public.claim_establishment(bigint, text, text, text, text) to authenticated;

-- ---- Replies to one rating -----------------------------------------------------------------
-- rating_id null = a general reply for the whole place, as until now.
alter table public.establishment_replies add column if not exists rating_id bigint references public.ratings(id) on delete cascade;
create index if not exists establishment_replies_rating_idx on public.establishment_replies (rating_id) where rating_id is not null;

-- Send (or change) a reply. It waits for review; the published one, if any, stays until the new one is approved.
create or replace function public.reply_as_establishment(p_bathroom_id bigint, p_rating_id bigint, p_body text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  c public.establishment_claims;
begin
  select * into c from public.establishment_claims x
    where x.bathroom_id = p_bathroom_id and x.user_id = me and x.status = 'approved';
  if not found then
    raise exception 'not confirmed for this place' using errcode = '42501';
  end if;
  if p_rating_id is not null and not exists (select 1 from public.ratings r
      where r.id = p_rating_id and r.bathroom_id = p_bathroom_id and r.status = 'approved') then
    raise exception 'rating not found' using errcode = 'P0002';
  end if;
  if (select count(*) from public.establishment_replies e where e.user_id = me and e.created_at > now() - interval '1 day') >= 40 then
    raise exception 'too many replies' using errcode = 'PT429';
  end if;
  -- A new row (not an update), so an admin who has the old text open can't approve one they haven't read.
  delete from public.establishment_replies e where e.user_id = me and e.bathroom_id = p_bathroom_id
    and e.rating_id is not distinct from p_rating_id and e.status = 'pending';
  insert into public.establishment_replies (bathroom_id, rating_id, body, author_name, author_role, contact_email, contact_phone, user_id)
  values (p_bathroom_id, p_rating_id, btrim(p_body), c.contact_name, c.contact_role, c.contact_email, c.contact_phone, me);
end $$;
revoke execute on function public.reply_as_establishment(bigint, bigint, text) from public, anon;
grant execute on function public.reply_as_establishment(bigint, bigint, text) to authenticated;

-- Remove my reply (waiting or published).
create or replace function public.delete_establishment_reply(p_bathroom_id bigint, p_rating_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.manages_establishment(p_bathroom_id) then
    raise exception 'not confirmed for this place' using errcode = '42501';
  end if;
  delete from public.establishment_replies e where e.user_id = (select auth.uid()) and e.bathroom_id = p_bathroom_id
    and e.rating_id is not distinct from p_rating_id and e.status in ('pending', 'approved');
end $$;
revoke execute on function public.delete_establishment_reply(bigint, bigint) from public, anon;
grant execute on function public.delete_establishment_reply(bigint, bigint) to authenticated;

-- When a changed reply is approved, the version it replaces goes away, so withdrawing the new one
-- never brings the old one back.
create or replace function public.establishment_replies_replace_old()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'approved' and old.status <> 'approved' and new.user_id is not null then
    delete from public.establishment_replies e where e.id <> new.id and e.status = 'approved' and e.user_id = new.user_id
      and e.bathroom_id = new.bathroom_id and e.rating_id is not distinct from new.rating_id;
  end if;
  return null;
end $$;
revoke execute on function public.establishment_replies_replace_old() from public, anon, authenticated;
drop trigger if exists establishment_replies_replace_old on public.establishment_replies;
create trigger establishment_replies_replace_old after update on public.establishment_replies
  for each row execute function public.establishment_replies_replace_old();

-- ---- What the place sees -------------------------------------------------------------------
-- My places and requests, with my general reply: the latest text I sent and the one published now.
create or replace function public.my_establishments()
returns table (bathroom_id bigint, name text, address text, city text, status text, reject_reason text, contact_role text,
  avg_score numeric, ratings_count integer, reply_body text, reply_status text, published_reply text)
language sql stable security definer set search_path = '' as $$
  select c.bathroom_id, b.name, b.address, b.city, c.status, c.reject_reason, c.contact_role,
    m.avg_score, m.ratings_count, last.body, last.status, pub.body
  from public.establishment_claims c
  join public.bathrooms b on b.id = c.bathroom_id
  left join public.bathrooms_map m on m.id = c.bathroom_id
  left join lateral (select e.body, e.status from public.establishment_replies e
    where e.bathroom_id = c.bathroom_id and e.user_id = c.user_id and e.rating_id is null and c.status = 'approved'
    order by e.created_at desc limit 1) last on true
  left join lateral (select e.body from public.establishment_replies e
    where e.bathroom_id = c.bathroom_id and e.user_id = c.user_id and e.rating_id is null and e.status = 'approved'
      and c.status = 'approved'
    order by e.created_at desc limit 1) pub on true
  where c.user_id = (select auth.uid())
  order by c.created_at;
$$;
revoke execute on function public.my_establishments() from public, anon;
grant execute on function public.my_establishments() to authenticated;

-- The published ratings of a place I manage: only what is already public (see /valoraciones), plus my replies.
-- can_reply is false for the first ratings, sent without a name: they aren't listed on the card.
create or replace function public.establishment_ratings(p_bathroom_id bigint)
returns table (id bigint, name text, verified boolean, rated_at timestamptz, visited_on date, score numeric, comment text,
  smell smallint, toilet smallint, floor smallint, nice smallint, has_paper boolean, has_soap boolean,
  can_reply boolean, reply_body text, reply_status text, published_reply text)
language sql stable security definer set search_path = '' as $$
  select r.id, coalesce(r.guest_name, split_part(btrim(p.name), ' ', 1)), r.user_id is not null, r.created_at, r.visited_on,
    round(public.rating_value(r), 1), case when r.comment_public then r.comment end,
    r.smell, r.toilet, r.floor, r.nice, r.has_paper, r.has_soap,
    (r.guest_name is not null or p.id is not null), last.body, last.status, pub.body
  from public.ratings r
  left join public.profiles p on p.id = r.user_id
  left join lateral (select e.body, e.status from public.establishment_replies e
    where e.rating_id = r.id and e.user_id = (select auth.uid()) order by e.created_at desc limit 1) last on true
  left join lateral (select e.body from public.establishment_replies e
    where e.rating_id = r.id and e.user_id = (select auth.uid()) and e.status = 'approved' order by e.created_at desc limit 1) pub on true
  where r.bathroom_id = p_bathroom_id and r.status = 'approved' and public.manages_establishment(p_bathroom_id)
  order by r.created_at desc;
$$;
revoke execute on function public.establishment_ratings(bigint) from public, anon;
grant execute on function public.establishment_ratings(bigint) to authenticated;

-- ---- What everyone sees on the card --------------------------------------------------------
-- The latest approved general reply (replies to one rating are shown under that rating).
create or replace function public.bathroom_reply(p_bathroom_id bigint)
returns table (body text, author_role text, replied_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select e.body, e.author_role, coalesce(e.reviewed_at, e.created_at)
  from public.establishment_replies e
  join public.bathrooms b on b.id = e.bathroom_id and b.published
  where e.bathroom_id = p_bathroom_id and e.status = 'approved' and e.rating_id is null
  order by coalesce(e.reviewed_at, e.created_at) desc
  limit 1;
$$;

-- Latest approved ratings (10, plus any older one with a reply), each with the establishment's reply.
drop function if exists public.bathroom_raters(bigint);
create function public.bathroom_raters(p_bathroom_id bigint)
returns table (name text, verified boolean, level smallint, rated_at timestamptz, visited_on date, comment text,
  reply text, reply_role text, replied_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select x.name, x.user_id is not null,
    case when x.user_id is null then 0::smallint else (select s.level from public.user_stats(x.user_id) s) end,
    x.created_at, x.visited_on, x.comment, x.body, x.author_role, x.replied_at
  from (
    select coalesce(r.guest_name, split_part(btrim(p.name), ' ', 1)) as name, r.user_id, r.created_at, r.visited_on,
      case when r.comment_public then r.comment end as comment, e.body, e.author_role, e.replied_at,
      row_number() over (order by r.created_at desc) as pos
    from public.ratings r
    join public.bathrooms b on b.id = r.bathroom_id and b.published
    left join public.profiles p on p.id = r.user_id
    left join lateral (select y.body, y.author_role, coalesce(y.reviewed_at, y.created_at) as replied_at
      from public.establishment_replies y where y.rating_id = r.id and y.status = 'approved'
      order by coalesce(y.reviewed_at, y.created_at) desc limit 1) e on true
    where r.bathroom_id = p_bathroom_id and r.status = 'approved' and (r.guest_name is not null or p.id is not null)
  ) x
  where x.pos <= 10 or x.body is not null
  order by x.created_at desc;
$$;
revoke execute on function public.bathroom_raters(bigint) from public;
grant execute on function public.bathroom_raters(bigint) to anon, authenticated;

-- ---- Keep data only as long as the privacy policy says ------------------------------------
-- As before, plus: rejected requests to manage a place are deleted after 12 months.
create or replace function public.purge_old_private_data()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.guest_actions where created_at < now() - interval '12 months';
  delete from public.establishment_claims where status = 'rejected' and reviewed_at < now() - interval '12 months';
  delete from public.content_reports where status <> 'open' and resolved_at < now() - interval '3 years';
  delete from public.establishment_replies where status = 'rejected' and reviewed_at < now() - interval '3 years';
  update public.establishment_replies set contact_email = 'borrado@poodies.app', contact_phone = null, ip_hash = null
    where status = 'approved' and reviewed_at < now() - interval '3 years' and contact_email <> 'borrado@poodies.app';
  return null;
end $$;
revoke execute on function public.purge_old_private_data() from public, anon, authenticated;

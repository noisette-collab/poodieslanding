-- A rating with an overall score of 1, 2 or 3 must come with a written reason (at least 10 characters).
-- The reason is private: only admins can read it (in /admin). It is never shown on the public map.
-- Run once in Supabase → SQL Editor for the poodies project.

-- 1. Allow text in "comment" again (it was blocked when ratings had no free text). The 300-character limit stays.
alter table public.ratings drop constraint if exists ratings_no_free_text;

-- 2. New ratings with a score of 3 or less need a reason. Only checked on insert, so older ratings
--    without one can still be approved or rejected. The trigger name sorts after ratings_fill_score,
--    so the score has already been computed from the items when this runs.
create or replace function public.ratings_require_reason()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.comment := nullif(btrim(new.comment), '');
  if new.score <= 3 and char_length(coalesce(new.comment, '')) < 10 then
    raise exception 'a score of 3 or less needs a reason' using errcode = 'P0001';
  end if;
  return new;
end $$;
revoke execute on function public.ratings_require_reason() from public, anon, authenticated;
drop trigger if exists ratings_require_reason on public.ratings;
create trigger ratings_require_reason before insert on public.ratings
  for each row execute function public.ratings_require_reason();

-- 3. Keep the reason private. Approved ratings are readable by anyone, so the API must not hand out
--    the "comment" column at all: read access is granted column by column, without "comment".
--    (If a column is added to ratings later, add it to this list too.)
revoke select on public.ratings from anon, authenticated;
grant select (id, bathroom_id, score, status, created_at, user_id, paper, soap, smell, floor, toilet, size,
              room_size, overall, toilet_count, has_brush, has_hygiene_products, has_air_freshener,
              has_hand_dryer, has_lock, has_baby_changer, is_accessible)
  on public.ratings to anon, authenticated;

-- 4. Admins read the reasons through this function (returns nothing for anyone else).
create or replace function public.admin_rating_comments()
returns table (id bigint, comment text)
language sql stable security definer set search_path = '' as $$
  select r.id, r.comment from public.ratings r
  where r.comment is not null and public.is_admin();
$$;
revoke execute on function public.admin_rating_comments() from public, anon;
grant execute on function public.admin_rating_comments() to authenticated;

-- Signed-in people can add a new place (picked from OpenStreetMap) and rate it.
-- New places stay "pending" (not on the public map) until an admin approves them.

alter table public.bathrooms
  add column status text not null default 'approved' check (status in ('pending', 'approved', 'rejected')),
  add column created_by uuid references auth.users(id) on delete set null,
  add column osm_type text check (osm_type in ('N', 'W', 'R')),
  add column osm_id bigint,
  add column category text check (char_length(category) <= 40);
alter table public.bathrooms alter column created_by set default auth.uid();
update public.bathrooms set status = case when published then 'approved' else 'pending' end;
alter table public.bathrooms alter column status set default 'pending';

-- The same OpenStreetMap place can only be added once (a rejected one can be proposed again).
create unique index bathrooms_one_per_osm_place on public.bathrooms (osm_type, osm_id)
  where osm_id is not null and status <> 'rejected';
create index bathrooms_created_by_idx on public.bathrooms (created_by);
create index bathrooms_status_idx on public.bathrooms (status);

-- "published" (used by the public map) always follows the status.
create or replace function public.bathrooms_sync_published()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.published := (new.status = 'approved');
  return new;
end $$;
revoke execute on function public.bathrooms_sync_published() from public, anon, authenticated;
create trigger bathrooms_sync_published before insert or update on public.bathrooms
  for each row execute function public.bathrooms_sync_published();

-- Limit spam: at most 10 places waiting for review per person, and 20 proposals a day.
create or replace function public.bathrooms_limit_proposals()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.created_by is not null and not public.is_admin() then
    if (select count(*) from public.bathrooms b where b.created_by = new.created_by and b.status = 'pending') >= 10
       or (select count(*) from public.bathrooms b where b.created_by = new.created_by and b.created_at > now() - interval '1 day') >= 20 then
      raise exception 'too many places waiting for review' using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.bathrooms_limit_proposals() from public, anon, authenticated;
create trigger bathrooms_limit_proposals before insert on public.bathrooms
  for each row execute function public.bathrooms_limit_proposals();

-- Who can do what.
revoke insert, update on public.bathrooms from anon, authenticated;
grant insert (name, address, city, lat, lng, status, created_by, osm_type, osm_id, category) on public.bathrooms to authenticated;
grant update (status) on public.bathrooms to authenticated;

create policy "Signed-in users with a profile can propose a place" on public.bathrooms
  for insert to authenticated with check (
    status = 'pending'
    and created_by = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
  );
create policy "Users read the places they proposed" on public.bathrooms
  for select to authenticated using (created_by = (select auth.uid()));
create policy "Admins moderate bathrooms" on public.bathrooms
  for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));

-- Ratings: besides published places, people can rate the place they just proposed (still pending).
drop policy "Signed-in users with a profile can send a rating for review" on public.ratings;
create policy "Signed-in users with a profile can send a rating for review" on public.ratings
  for insert to authenticated with check (
    status = 'pending'
    and user_id = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
    and exists (select 1 from public.bathrooms b where b.id = ratings.bathroom_id
                and (b.published or (b.created_by = (select auth.uid()) and b.status = 'pending')))
  );

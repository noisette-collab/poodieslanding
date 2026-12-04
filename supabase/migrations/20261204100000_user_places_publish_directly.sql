begin;
-- Places added by signed-in people go straight onto the public map (no admin approval).
-- Their ratings are still reviewed before they count.

alter table public.bathrooms alter column status set default 'approved';

drop policy "Signed-in users with a profile can propose a place" on public.bathrooms;
create policy "Signed-in users with a profile can add a place" on public.bathrooms
  for insert to authenticated with check (
    status = 'approved'
    and created_by = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
  );

-- Limit spam: at most 20 new places a day per person.
create or replace function public.bathrooms_limit_proposals()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.created_by is not null and not public.is_admin() then
    if (select count(*) from public.bathrooms b where b.created_by = new.created_by and b.created_at > now() - interval '1 day') >= 20 then
      raise exception 'too many new places today' using errcode = 'P0001';
    end if;
  end if;
  return new;
end $$;

-- Places people already added and that were waiting for review go on the map now.
update public.bathrooms set status = 'approved' where status = 'pending' and created_by is not null;

commit;

-- The written reason only needs 3 characters (e.g. "es enano"), not 10. Applied in Supabase on 2026-12-05.
create or replace function public.ratings_require_reason()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.comment := nullif(btrim(new.comment), '');
  if char_length(coalesce(new.comment, '')) < 3 then
    raise exception 'a rating needs a reason' using errcode = 'P0001';
  end if;
  return new;
end $$;

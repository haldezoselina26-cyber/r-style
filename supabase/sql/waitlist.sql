-- R-Style : "coming soon" waitlist (email only)
create table if not exists public.waitlist (
  id bigserial primary key,
  email text not null unique,
  lang text,
  created_at timestamptz not null default now()
);
alter table public.waitlist enable row level security;

create or replace function public.waitlist_join(p_email text, p_lang text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare e text := lower(trim(coalesce(p_email, ''))); pos bigint; total bigint;
begin
  if length(e) > 200 or e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return json_build_object('ok', false, 'reason', 'bad_email');
  end if;
  insert into waitlist (email, lang) values (e, left(coalesce(p_lang, ''), 8)) on conflict (email) do nothing;
  select id into pos from waitlist where email = e;
  select count(*) into total from waitlist;
  return json_build_object('ok', true, 'position', (select count(*) from waitlist w where w.id <= pos), 'total', total);
end;
$$;
revoke all on function public.waitlist_join(text, text) from public;
grant execute on function public.waitlist_join(text, text) to anon, authenticated;

create or replace function public.waitlist_count()
returns bigint language sql security definer set search_path = public as $$ select count(*) from waitlist $$;
revoke all on function public.waitlist_count() from public;
grant execute on function public.waitlist_count() to anon, authenticated;

select 'OK' as resultat;

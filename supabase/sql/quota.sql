-- R-Style : limite de Ruby (4 questions/jour gratuites) + plafond global par jour
create table if not exists public.ai_usage (
  user_id uuid not null,
  day date not null default current_date,
  kind text not null,
  n int not null default 0,
  primary key (user_id, day, kind)
);
alter table public.ai_usage enable row level security;

create table if not exists public.gold_members (
  user_id uuid primary key,
  until date
);
alter table public.gold_members enable row level security;

create or replace function public.ai_take(p_kind text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  vip boolean;
  lim int;
  cap int;
  used int;
  total int;
begin
  if uid is null then
    return json_build_object('ok', false, 'reason', 'not_signed_in');
  end if;
  if p_kind not in ('chat', 'aux', 'img') then p_kind := 'aux'; end if;

  vip := exists (select 1 from staff where user_id = uid)
      or exists (select 1 from gold_members where user_id = uid and (until is null or until >= current_date));

  lim := case p_kind when 'chat' then (case when vip then 300 else 4 end)
                   when 'img'  then (case when vip then 30  else 2 end)
                   else             (case when vip then 300 else 30 end) end;

  -- plafond global pour tous les gratuits ensemble (environ 1 $ par jour au maximum)
  if not vip then
    cap := case p_kind when 'chat' then 2000 when 'img' then 25 else 3000 end;
    select coalesce(sum(u.n), 0) into total from ai_usage u
      where u.day = current_date and u.kind = p_kind
        and not exists (select 1 from staff s where s.user_id = u.user_id)
        and not exists (select 1 from gold_members g where g.user_id = u.user_id);
    if total >= cap then
      return json_build_object('ok', false, 'reason', 'global_cap', 'limit', lim);
    end if;
  end if;

  insert into ai_usage (user_id, day, kind, n) values (uid, current_date, p_kind, 1)
    on conflict (user_id, day, kind) do update set n = ai_usage.n + 1
    returning n into used;

  if used > lim then
    update ai_usage set n = n - 1 where user_id = uid and day = current_date and ai_usage.kind = p_kind;
    return json_build_object('ok', false, 'reason', 'daily_limit', 'limit', lim);
  end if;
  return json_build_object('ok', true, 'left', lim - used, 'limit', lim);
end;
$$;

revoke all on function public.ai_take(text) from public, anon;
grant execute on function public.ai_take(text) to authenticated;

select 'OK' as resultat;

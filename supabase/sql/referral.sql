-- R-Style : "invite a friend". The inviter gets +5 Ruby questions only when the friend really creates an account.
create table if not exists public.referrals (
  invitee uuid primary key,
  inviter uuid not null,
  created_at timestamptz not null default now()
);
alter table public.referrals enable row level security;

create table if not exists public.ai_bonus (
  user_id uuid primary key,
  chat int not null default 0
);
alter table public.ai_bonus enable row level security;

-- called by the NEW friend's app right after her account is created
create or replace function public.claim_referral(p_username text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  inv uuid;
  born timestamptz;
  given int;
begin
  if uid is null then return json_build_object('ok', false, 'reason', 'not_signed_in'); end if;
  select id into inv from profiles where lower(username) = lower(trim(both '@' from coalesce(p_username, ''))) limit 1;
  if inv is null or inv = uid then return json_build_object('ok', false, 'reason', 'no_inviter'); end if;
  -- only a brand new account counts (made in the last 3 days), and only once
  select created_at into born from auth.users where id = uid;
  if born is null or born < now() - interval '3 days' then return json_build_object('ok', false, 'reason', 'not_new'); end if;
  if exists (select 1 from referrals where invitee = uid) then return json_build_object('ok', false, 'reason', 'already'); end if;
  select count(*) into given from referrals where inviter = inv;
  insert into referrals (invitee, inviter) values (uid, inv);
  if given < 50 then
    insert into ai_bonus (user_id, chat) values (inv, 5)
      on conflict (user_id) do update set chat = ai_bonus.chat + 5;
  end if;
  return json_build_object('ok', true);
end;
$$;
revoke all on function public.claim_referral(text) from public, anon;
grant execute on function public.claim_referral(text) to authenticated;

-- how many friends joined thanks to me, and how many bonus questions I have
create or replace function public.my_referrals()
returns json
language sql
security definer
set search_path = public
as $$
  select json_build_object(
    'friends', (select count(*) from referrals where inviter = auth.uid()),
    'bonus', coalesce((select chat from ai_bonus where user_id = auth.uid()), 0));
$$;
revoke all on function public.my_referrals() from public, anon;
grant execute on function public.my_referrals() to authenticated;

-- daily limit, now using bonus questions when the 4 free ones are used up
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
  b int;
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
    if p_kind = 'chat' then
      update ai_bonus set chat = chat - 1 where user_id = uid and chat > 0 returning chat into b;
      if found then
        return json_build_object('ok', true, 'left', 0, 'bonus', b, 'limit', lim);
      end if;
    end if;
    return json_build_object('ok', false, 'reason', 'daily_limit', 'limit', lim);
  end if;
  return json_build_object('ok', true, 'left', lim - used, 'limit', lim);
end;
$$;

revoke all on function public.ai_take(text) from public, anon;
grant execute on function public.ai_take(text) to authenticated;

select 'OK' as resultat;

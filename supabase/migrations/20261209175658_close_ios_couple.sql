-- A shared space can be claimed by one partner and cannot be reused after separation.
alter table public.ios_couples
  add column if not exists invite_claimed boolean not null default false,
  add column if not exists closed_at timestamptz;

update public.ios_couples c
set invite_claimed = true
where (select count(*) from public.members m where m.couple_id = c.id) = 2;

create or replace function public.join_couple(invite text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  target public.ios_couples%rowtype;
  current_space uuid;
begin
  if actor is null then
    raise exception 'not authenticated';
  end if;
  select * into target from public.ios_couples
  where invite_code = upper(trim(invite)) for update;
  if not found or target.closed_at is not null then
    raise exception 'invite unavailable';
  end if;

  select couple_id into current_space from public.members where user_id = actor;
  if current_space = target.id then
    return target.id;
  end if;
  if current_space is not null then
    raise exception 'leave the current space first';
  end if;
  if target.invite_claimed or
     (select count(*) from public.members where couple_id = target.id) <> 1 then
    raise exception 'invite unavailable';
  end if;

  insert into public.members (user_id, couple_id) values (actor, target.id);
  update public.ios_couples set invite_claimed = true where id = target.id;
  return target.id;
end;
$$;

create or replace function public.leave_couple()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  target uuid;
begin
  if actor is null then
    raise exception 'not authenticated';
  end if;
  select couple_id into target from public.members where user_id = actor;
  if target is null then
    return;
  end if;
  -- Serialize closing with a concurrent claim of the invitation.
  perform 1 from public.ios_couples where id = target for update;
  if not exists (select 1 from public.members where user_id = actor and couple_id = target) then
    return;
  end if;
  update public.ios_couples set closed_at = now() where id = target;
  delete from public.presence where couple_id = target;
  delete from public.members where couple_id = target;
end;
$$;

revoke all on function public.join_couple(text) from public, anon;
revoke all on function public.leave_couple() from public, anon;
grant execute on function public.join_couple(text) to authenticated;
grant execute on function public.leave_couple() to authenticated;

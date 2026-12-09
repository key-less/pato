-- Run against a disposable database after applying the iOS migrations.
begin;
insert into auth.users (id) values
  ('10000000-0000-0000-0000-000000000001'),
  ('10000000-0000-0000-0000-000000000002'),
  ('10000000-0000-0000-0000-000000000003');

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select set_config('pato.test_invite', public.create_couple(), true);
insert into public.items (couple_id, id, kind, payload, updated_at)
values (public.my_couple_id(), gen_random_uuid(), 'memory', '{}', 1);
insert into storage.objects (bucket_id, name)
values ('media', public.my_couple_id() || '/test.jpg');

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
select public.join_couple(current_setting('pato.test_invite'));

do $$
begin
  if (select count(*) from public.items) <> 1 or
     (select count(*) from storage.objects where bucket_id = 'media') <> 1 then
    raise exception 'The invited partner should see the shared records and media.';
  end if;
end;
$$;
select public.leave_couple();

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
  if public.my_couple_id() is not null or exists (select 1 from public.items) or
     exists (select 1 from storage.objects where bucket_id = 'media') then
    raise exception 'Closing the couple must revoke both memberships and access to the old space.';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
  begin
    perform public.join_couple(current_setting('pato.test_invite'));
    raise exception 'A closed invitation must never be accepted.';
  exception when raise_exception then
    if sqlerrm <> 'invite unavailable' then raise; end if;
  end;
  if public.my_couple_id() is not null or exists (select 1 from public.items) then
    raise exception 'An unrelated account must not see the old space.';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select public.create_couple();
do $$
begin
  if public.my_couple_id() is null or exists (select 1 from public.items) or
     exists (select 1 from storage.objects where bucket_id = 'media') then
    raise exception 'A new space must start without the old data.';
  end if;
end;
$$;
rollback;

begin;
insert into auth.users (id) values
  ('11000000-0000-0000-0000-000000000001'),
  ('11000000-0000-0000-0000-000000000002'),
  ('11000000-0000-0000-0000-000000000003');

set local role authenticated;
select set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000001', true);
select set_config('pato.test_invite', public.create_couple(), true);

do $$
declare
  space uuid := public.my_couple_id();
  id uuid := gen_random_uuid();
  original jsonb := jsonb_build_object('id', id, 'kind', 'specialDate', 'updated_at', 1,
                                       'deleted', false, 'payload', '{"title":"Cena"}'::jsonb);
  result record;
begin
  select * into result from public.sync_pato_items(space, jsonb_build_array(original));
  if not result.applied or result.item->>'revision' is distinct from '1' then
    raise exception 'A new item must start at revision 1.';
  end if;

  select * into result from public.sync_pato_items(space, jsonb_build_array(original));
  if not result.applied or result.item->>'revision' is distinct from '1' then
    raise exception 'Retrying the same insert must not increment its revision.';
  end if;

  perform set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000002', true);
  perform public.join_couple(current_setting('pato.test_invite'));
  select * into result from public.sync_pato_items(space, jsonb_build_array(
    original || '{"revision":1,"updated_at":2,"payload":{"title":"Cena a las ocho"}}'));
  if not result.applied or result.item->>'revision' is distinct from '2' then
    raise exception 'An edit based on the latest revision must succeed.';
  end if;

  perform set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000001', true);
  select * into result from public.sync_pato_items(space, jsonb_build_array(
    original || '{"revision":1,"updated_at":9999,"payload":{"title":"Cena a las siete"}}'));
  if result.applied or result.item#>>'{payload,title}' is distinct from 'Cena a las ocho' then
    raise exception 'An outdated revision must lose even with a later device timestamp.';
  end if;

  select * into result from public.sync_pato_items(space, jsonb_build_array(
    original || '{"revision":2,"updated_at":3,"deleted":true}'));
  if not result.applied or result.item->>'deleted' is distinct from 'true' then
    raise exception 'The latest revision must accept a deletion.';
  end if;

  select * into result from public.sync_pato_items(space, jsonb_build_array(
    original || '{"revision":2,"updated_at":10000}'));
  if result.applied or result.item->>'deleted' is distinct from 'true' then
    raise exception 'A delayed edit must not revive a deleted item.';
  end if;

  perform set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000003', true);
  begin
    perform public.sync_pato_items(space, jsonb_build_array(original));
    raise exception 'An unrelated account must not write to this space.';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
rollback;

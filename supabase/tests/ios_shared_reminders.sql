begin;
insert into auth.users (id) values
  ('12000000-0000-0000-0000-000000000001'),
  ('12000000-0000-0000-0000-000000000002'),
  ('12000000-0000-0000-0000-000000000003');

set local role authenticated;
select set_config('request.jwt.claim.sub', '12000000-0000-0000-0000-000000000001', true);
select set_config('pato.test_invite', public.create_couple(), true);

do $$
declare
  space uuid := public.my_couple_id();
  reminder uuid := gen_random_uuid();
  draft jsonb := jsonb_build_object('id', reminder, 'kind', 'sharedReminder', 'updated_at', 1,
                                   'deleted', false, 'payload', '{"title":"Cena","place":"Casa"}'::jsonb);
  response record;
begin
  select * into response from public.sync_pato_items(space, jsonb_build_array(draft));
  if not response.applied then raise exception 'The creator could not save the shared reminder.'; end if;

  perform set_config('request.jwt.claim.sub', '12000000-0000-0000-0000-000000000002', true);
  perform public.join_couple(current_setting('pato.test_invite'));
  if not exists (select 1 from public.items where id = reminder and kind = 'sharedReminder') then
    raise exception 'The invited partner could not see the shared reminder.';
  end if;
  select * into response from public.sync_pato_items(space, jsonb_build_array(
    draft || '{"revision":1,"updated_at":2,"payload":{"title":"Cena a las ocho","place":"Casa"}}'));
  if not response.applied or response.item#>>'{payload,title}' <> 'Cena a las ocho' then
    raise exception 'The invited partner could not update the shared reminder.';
  end if;

  perform set_config('request.jwt.claim.sub', '12000000-0000-0000-0000-000000000003', true);
  if exists (select 1 from public.items where id = reminder) then
    raise exception 'An unrelated account can see a shared reminder.';
  end if;

  perform set_config('request.jwt.claim.sub', '12000000-0000-0000-0000-000000000001', true);
  perform public.leave_couple();
  perform set_config('request.jwt.claim.sub', '12000000-0000-0000-0000-000000000002', true);
  if exists (select 1 from public.items where id = reminder) then
    raise exception 'The former partner can still see the shared reminder.';
  end if;
end;
$$;
rollback;

alter table public.items
  add column if not exists revision bigint not null default 1 check (revision > 0);

-- Older app builds still write through the table endpoint.
create or replace function public.guard_pato_item_revision()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if old.deleted and not new.deleted then
    return null;
  end if;
  if new.revision = old.revision then
    if new.updated_at <= old.updated_at then
      return null;
    end if;
    new.revision := old.revision + 1;
  elsif new.revision <> old.revision + 1 then
    raise exception 'invalid item revision';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_pato_item_revision() from public, anon, authenticated;

drop trigger if exists guard_pato_item_revision on public.items;
create trigger guard_pato_item_revision
before update on public.items
for each row execute function public.guard_pato_item_revision();

create or replace function public.sync_pato_items(space_id uuid, changes jsonb)
returns table (applied boolean, item jsonb)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  change record;
  saved public.items%rowtype;
  written boolean;
begin
  if auth.uid() is null or space_id is null or space_id is distinct from public.my_couple_id() then
    raise exception 'not a member of this space' using errcode = '42501';
  end if;

  -- Acquire row locks in the same order when two devices send a batch.
  for change in
    select * from jsonb_to_recordset(changes) as entry(
      id uuid, kind text, payload jsonb, updated_at double precision, deleted boolean, revision bigint
    ) order by entry.id
  loop
    if change.revision is null then
      insert into public.items as target (couple_id, id, kind, payload, updated_at, deleted)
      values (space_id, change.id, change.kind, change.payload, change.updated_at, change.deleted)
      on conflict (couple_id, id) do nothing
      returning target.* into saved;
    else
      update public.items as target set
        kind = change.kind,
        payload = change.payload,
        updated_at = greatest(target.updated_at + 0.001, change.updated_at),
        deleted = change.deleted,
        revision = target.revision + 1
      where target.couple_id = space_id and target.id = change.id
        and target.revision = change.revision
      returning target.* into saved;
    end if;
    written := found;

    if not written then
      select target.* into saved from public.items as target
      where target.couple_id = space_id and target.id = change.id;
      if not found then
        raise exception 'item unavailable in this space';
      end if;
      -- A response may have been lost after the same change was committed.
      written := saved.kind = change.kind and saved.payload = change.payload
        and saved.deleted = change.deleted;
    end if;

    return query select written, to_jsonb(saved);
  end loop;
end;
$$;

revoke all on function public.sync_pato_items(uuid, jsonb) from public, anon;
grant execute on function public.sync_pato_items(uuid, jsonb) to authenticated;

-- Shared reminders use the existing item revisions and couple membership policies.
alter table public.items
  drop constraint items_kind_check,
  add constraint items_kind_check
    check (kind in ('memory', 'specialDate', 'letter', 'profile', 'couple', 'sharedReminder'));

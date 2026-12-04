-- =============================================================================
-- AgriSense — Migration 006: provisional references
--
-- A farmer who registers without an RSBSA number gets a provisional reference,
-- PROV- followed by six digits, so the account has something the farmer and
-- the staff can quote until the Municipal Agriculture Office enrols them.
--
-- It is NOT an RSBSA number and nothing may treat it as one. It lives in its
-- own column, public.lookup_rsbsa() (migration 004) never reads it, and it does
-- not make an account verified.
--
-- Only the database issues one, from a sequence, when the account is created.
-- The app does not send one, and a value sent by any client is replaced.
-- Recording an RSBSA number on the account clears it.
--
-- Accounts that already exist are NOT changed: see the optional statement at
-- the end.
--
-- REQUIRED by the app version that shows provisional references. That version
-- reads the new column, so until this has been run, sign-in stops with a
-- message naming this file.
--
-- Run in Supabase Dashboard -> SQL Editor -> New Query -> Run. Safe to re-run:
-- a second run neither restarts the sequence nor changes a reference already
-- issued.
-- =============================================================================

-- 1. Where the numbers come from ----------------------------------------------
--
-- NO CYCLE: if the six digits ever run out, registration without a number
-- stops with an error instead of issuing a reference another farmer has had.
-- A registration that fails part-way uses up its number, so gaps are normal.
create sequence if not exists public.provisional_reference_seq
  as integer minvalue 1 maxvalue 999999 start with 1 no cycle;

comment on sequence public.provisional_reference_seq is
  'Source of profiles.provisional_reference, used only by the trigger function '
  'set_provisional_reference(). Never reset it: references would repeat.';

-- schema.sql grants every sequence to the app's roles. This one is not for app
-- clients; the trigger function below is the only thing that uses it.
revoke all on sequence public.provisional_reference_seq
  from anon, authenticated, public;

-- 2. The column ---------------------------------------------------------------
alter table public.profiles
  add column if not exists provisional_reference text;

comment on column public.profiles.provisional_reference is
  'Provisional reference — not an RSBSA number. PROV-000001, issued by '
  'AgriSense to a farmer who registered without an RSBSA number. Null whenever '
  'rsbsa_number is set. It is not evidence of residency.';

-- A blank rsbsa_number counts as none, as in migration 004's unique index.
alter table public.profiles
  drop constraint if exists profiles_provisional_reference_check;
alter table public.profiles
  add constraint profiles_provisional_reference_check check (
    provisional_reference is null
    or (coalesce(btrim(rsbsa_number), '') = ''
        and provisional_reference ~ '^PROV-[0-9]{6}$')
  );

create unique index if not exists profiles_provisional_reference_uidx
  on public.profiles(provisional_reference);

-- 3. Issue it, keep it, clear it ----------------------------------------------
--
-- * An account with an RSBSA number never has a provisional reference.
--   Recording a number on an existing account clears the one it had.
-- * A new farmer account without a number is issued the next one. Staff and
--   cooperative accounts are not farmers and get none.
-- * Once issued, it does not change for as long as the account has no number.
--
-- SECURITY DEFINER because app clients may not use the sequence themselves.
create or replace function public.set_provisional_reference()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(btrim(new.rsbsa_number), '') <> '' then
    new.provisional_reference := null;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    if old.provisional_reference is not null then
      new.provisional_reference := old.provisional_reference;
      return new;
    end if;
    -- An older account without one stays without one, unless the update asks
    -- for it by setting the column (the optional statement in migration 006).
    if new.provisional_reference is null then
      return new;
    end if;
  end if;

  if new.role = 'farmer' then
    new.provisional_reference :=
      'PROV-' || lpad(nextval('public.provisional_reference_seq')::text, 6, '0');
  else
    new.provisional_reference := null;
  end if;
  return new;
end;
$$;

revoke all on function public.set_provisional_reference()
  from anon, authenticated, public;

comment on function public.set_provisional_reference() is
  'Trigger on profiles: issues a PROV- reference to a farmer registered without '
  'an RSBSA number, and clears it when a number is recorded.';

drop trigger if exists profiles_provisional_reference on public.profiles;
create trigger profiles_provisional_reference
  before insert or update of rsbsa_number, provisional_reference
  on public.profiles
  for each row execute function public.set_provisional_reference();

-- =============================================================================
-- OPTIONAL — farmers who registered without a number BEFORE this migration.
-- They stay without a reference until you decide otherwise. To issue them one
-- each, delete the leading dashes from the lines below and run them once. The
-- trigger replaces 'next' with the next reference; farmers who already have one
-- keep it.
--
-- update public.profiles
--    set provisional_reference = 'next'
--  where role = 'farmer'
--    and coalesce(btrim(rsbsa_number), '') = ''
--    and provisional_reference is null;
--
-- Read-only review — every farmer without an RSBSA number:
--   select id, first_name, last_name, barangay, provisional_reference,
--          verification, created_at
--     from public.profiles
--    where role = 'farmer' and coalesce(btrim(rsbsa_number), '') = ''
--    order by provisional_reference nulls first;
-- =============================================================================

-- =============================================================================
-- AgriSense: catch-up script, migrations 004, 005, 006, 008 and 009 in order.
--
-- For a Supabase project that already has 002, 003 and 007 but not the later
-- ones (the mobile app then fails at sign-in with "column
-- profiles.provisional_reference does not exist").
--
-- Run ONCE in Supabase Dashboard -> SQL Editor -> New Query -> paste all -> Run.
-- Every part is safe to re-run. Changes to existing rows are limited to:
--   * 005: clears bagsakan_id on production reports whose channel is not
--          'bagsakan'. Each cleared value is first copied into
--          migration_005_cleared_report_hubs, so it can be reviewed or undone.
--   * 008: gives every existing planting a planting_id and a cycle_number.
--   * 004, 006, 009: add tables, columns, a sequence, triggers and a storage
--          bucket. Existing accounts and rows are not changed.
--
-- The files below are copies of supabase/migrations/004, 005, 006, 008 and 009.
-- The only difference: in 004, accounts that already share an RSBSA number no
-- longer abort the script (see the CHANGED note there). Re-run it after fixing
-- the duplicates to add the one-account-per-number rule.
-- =============================================================================



-- ############################################################################
-- ## migrations/004_rsbsa_registry.sql
-- ############################################################################

-- =============================================================================
-- AgriSense — Migration 004: MAO RSBSA registry lookup
--
-- Lets a farmer who is already enrolled in the RSBSA look up their own record
-- by RSBSA number during registration and pre-fill the form.
--
-- This migration creates the STRUCTURE only. It inserts no farmer records.
-- The registry is filled from the Municipal Agriculture Office's own RSBSA
-- export — see docs/RSBSA_INTEGRATION.md for the import procedure and
-- datasets/rsbsa_registry_template.csv for the column layout.
--
-- Run in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run.
-- =============================================================================

-- 1. Registry table -----------------------------------------------------------
--
-- Holds only what registration needs. Do NOT add birth dates, ID numbers,
-- household, income, or other RSBSA enrollment fields: data minimisation
-- under the Data Privacy Act of 2012 (RA 10173).
create table if not exists public.rsbsa_registry (
  -- As issued, canonical dashed form: RR-PP-MM-BBB-SSSSSS.
  rsbsa_number    text primary key,
  -- Digits only; what lookups and duplicate checks compare on.
  rsbsa_key       text generated always as
                    (regexp_replace(rsbsa_number, '\D', '', 'g')) stored,
  first_name      text not null,
  middle_name     text,
  last_name       text not null,
  name_extension  text,            -- Jr., Sr., III
  contact_number  text,
  barangay        text,            -- barangay of residence
  farm_barangay   text,            -- where the parcel is
  farm_area_ha    numeric check (farm_area_ha is null or farm_area_ha >= 0),
  -- Provenance of each row, so a bad import can be traced and rolled back.
  source_batch    text not null,   -- e.g. 'MAO-RSBSA-2026-11'
  imported_at     timestamptz not null default now(),
  constraint rsbsa_registry_key_len check (length(rsbsa_key) = 15)
);
create unique index if not exists rsbsa_registry_key_uidx
  on public.rsbsa_registry(rsbsa_key);

comment on table public.rsbsa_registry is
  'Read-only copy of the MAO RSBSA enrollment list for the municipality. '
  'Not readable by app clients; accessed only via public.lookup_rsbsa().';

-- 2. Lock the table down ------------------------------------------------------
--
-- Every other AgriSense table runs with RLS disabled and full anon grants
-- (schema.sql). This one must not: the anon key ships inside the app, so a
-- grant here would let anyone download every farmer's details.
--
-- RLS on + no policies + no grants = no direct access for anon/authenticated.
-- schema.sql also sets DEFAULT PRIVILEGES granting new tables to anon, which
-- is why the explicit revoke below is required, not optional.
-- (Not FORCE ROW LEVEL SECURITY: the lookup function below runs as the table
-- owner and must be able to read it.)
alter table public.rsbsa_registry enable row level security;
revoke all on public.rsbsa_registry from anon, authenticated, public;

-- 2b. Lookup throttle ---------------------------------------------------------
--
-- Exact-match-only lookups still allow guessing: Tubungan numbers share the
-- 06-30-79 prefix, so a script could walk the sequence numbers. Each lookup is
-- logged per client IP (as forwarded by the Supabase API gateway) and a client
-- exceeding the limit is refused for the rest of the window.
create table if not exists public.rsbsa_lookup_log (
  id          bigint generated always as identity primary key,
  client_ip   text not null,
  looked_up_at timestamptz not null default now()
);
create index if not exists rsbsa_lookup_log_ip_time_idx
  on public.rsbsa_lookup_log(client_ip, looked_up_at desc);
alter table public.rsbsa_lookup_log enable row level security;
revoke all on public.rsbsa_lookup_log from anon, authenticated, public;

-- 3. The only way in: exact-number lookup ------------------------------------
--
-- * Exact match on all 15 digits; anything else returns no rows. No partial,
--   prefix, wildcard, or name search, so the registry cannot be browsed.
-- * At most one row, with only the fields registration needs.
-- * If an AgriSense account already uses the number, NO personal details are
--   returned — only already_registered = true. Whoever is asking may not be
--   that farmer.
create or replace function public.lookup_rsbsa(p_rsbsa text)
returns table (
  rsbsa_number        text,
  first_name          text,
  middle_name         text,
  last_name           text,
  name_extension      text,
  contact_number      text,
  barangay            text,
  farm_barangay       text,
  farm_area_ha        numeric,
  already_registered  boolean
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_key     text := regexp_replace(coalesce(p_rsbsa, ''), '\D', '', 'g');
  v_headers json;
  v_ip      text;
  v_recent  int;
  -- At most 10 lookups per client per 15 minutes: ample for a farmer
  -- correcting a typo, far too few to walk the number space.
  c_limit   constant int := 10;
  c_window  constant interval := interval '15 minutes';
begin
  begin
    v_headers := current_setting('request.headers', true)::json;
  exception when others then
    v_headers := null;
  end;
  v_ip := coalesce(
    split_part(v_headers ->> 'x-forwarded-for', ',', 1),
    v_headers ->> 'x-real-ip',
    'unknown'
  );

  select count(*) into v_recent
  from public.rsbsa_lookup_log
  where client_ip = v_ip and looked_up_at > now() - c_window;

  if v_recent >= c_limit then
    -- PTxxx codes are returned by PostgREST as HTTP status xxx.
    raise exception 'Too many RSBSA lookups. Try again in a few minutes.'
      using errcode = 'PT429';
  end if;

  insert into public.rsbsa_lookup_log(client_ip) values (v_ip);
  -- Keep the log small; it only needs the current window.
  delete from public.rsbsa_lookup_log where looked_up_at < now() - interval '1 day';

  if length(v_key) <> 15 then
    return;
  end if;

  if exists (
    select 1 from public.profiles p
    where p.rsbsa_number is not null
      and regexp_replace(p.rsbsa_number, '\D', '', 'g') = v_key
  ) then
    return query
      select null::text, null::text, null::text, null::text, null::text,
             null::text, null::text, null::text, null::numeric, true;
    return;
  end if;

  return query
    select r.rsbsa_number, r.first_name, r.middle_name, r.last_name,
           r.name_extension, r.contact_number, r.barangay, r.farm_barangay,
           r.farm_area_ha, false
    from public.rsbsa_registry r
    where r.rsbsa_key = v_key
    limit 1;
end;
$$;

revoke all on function public.lookup_rsbsa(text) from public;
grant execute on function public.lookup_rsbsa(text) to anon, authenticated;

comment on function public.lookup_rsbsa(text) is
  'Registration pre-fill: returns the single RSBSA registry row whose number '
  'exactly matches p_rsbsa, or only already_registered=true if an account '
  'already uses it.';

-- 4. One AgriSense account per RSBSA number ----------------------------------
--
-- Compared on digits only, so '999999001000123' and '99-99-99-001-000123'
-- count as the same number. If existing data already has duplicates, this
-- stops with a list of them instead of failing with a bare index error.
-- Resolve them (with the MAO) and re-run.
-- CHANGED FOR THE CATCH-UP SCRIPT (migration 004 originally stops here).
-- If accounts already share an RSBSA number, the unique rule cannot be created.
-- Instead of aborting the whole script, this reports the duplicates in a notice
-- and skips ONLY that index; everything else still runs. After the MAO has
-- decided which account keeps each number, re-run this script: the index is
-- then created. Until then two accounts can hold the same number.
do $$
declare
  dupes text;
begin
  select string_agg(k || ' (' || n || ' accounts)', ', ')
    into dupes
  from (
    select regexp_replace(rsbsa_number, '\D', '', 'g') as k, count(*) as n
    from public.profiles
    where rsbsa_number is not null and btrim(rsbsa_number) <> ''
    group by 1
    having count(*) > 1
  ) d;

  if dupes is not null then
    raise notice
      'SKIPPED the one-account-per-RSBSA-number index: duplicates exist: %', dupes;
  else
    execute $q$
      create unique index if not exists profiles_rsbsa_key_uidx
        on public.profiles ((regexp_replace(rsbsa_number, '\D', '', 'g')))
        where rsbsa_number is not null and btrim(rsbsa_number) <> ''
    $q$;
  end if;
end;
$$;


-- ############################################################################
-- ## migrations/005_data_integrity_and_synthetic_guard.sql
-- ############################################################################

-- =============================================================================
-- AgriSense — Migration 005: data-integrity repairs & synthetic-data guard
--
-- 1. Clears bagsakan_id on production reports whose sales channel is not
--    'bagsakan'. The app records a hub only for bagsakan deliveries, so a hub
--    on any other channel contradicts the report's own channel. Such links can
--    only have come from the guessing backfill that earlier versions of
--    migration 003 ran (direct_market -> Iloilo Terminal, neighbouring
--    municipality -> Guimbal). Every cleared value is copied first into
--    public.migration_005_cleared_report_hubs, so the change can be reviewed
--    or reversed.
-- 2. bagsakans.capacity_tons defaults to 0 ("not recorded") instead of an
--    assumed 50 t.
-- 3. Synthetic RSBSA guard: a registry row is in the reserved synthetic test
--    range (99-99-99-…) if and only if its source_batch is
--    'SYNTHETIC-TEST-DATA'. A real MAO import cannot use the test range, and
--    test rows cannot sit under a real batch name.
--
-- What this migration CANNOT repair. After the old 003 backfill ran, these rows
-- look exactly like ones a person recorded, so no query can tell them apart:
--   * bagsakan-channel reports the backfill linked to Tubungan Municipal
--     Bagsakan (b0000000-0000-4000-8000-000000000001);
--   * declarations the backfill linked to a hub (the farmer's default, or
--     Tubungan when there was none);
--   * profiles.default_bagsakan_id values derived from those guesses.
-- Use the read-only review queries at the end of this file and correct them
-- with the farmers or technicians concerned.
--
-- Run in Supabase Dashboard -> SQL Editor -> New Query -> Run. Safe to re-run.
-- =============================================================================

-- 1. Hubs on reports that were not bagsakan deliveries -------------------------
create table if not exists public.migration_005_cleared_report_hubs (
  report_id        uuid primary key,
  bagsakan_id      uuid not null,
  sold_to_channel  text not null,
  cleared_at       timestamptz not null default now()
);
comment on table public.migration_005_cleared_report_hubs is
  'Hub links removed by migration 005 from production reports whose channel '
  'was not bagsakan. Restore with: update production_reports r set '
  'bagsakan_id = c.bagsakan_id from migration_005_cleared_report_hubs c '
  'where r.id = c.report_id;';
-- Internal audit table: not for app clients (schema.sql grants new tables to
-- anon by default, so the revoke is required).
alter table public.migration_005_cleared_report_hubs enable row level security;
revoke all on public.migration_005_cleared_report_hubs
  from anon, authenticated, public;

insert into public.migration_005_cleared_report_hubs
  (report_id, bagsakan_id, sold_to_channel)
select id, bagsakan_id, sold_to_channel::text
  from public.production_reports
 where bagsakan_id is not null
   and sold_to_channel <> 'bagsakan'
on conflict (report_id) do nothing;

update public.production_reports
   set bagsakan_id = null
 where bagsakan_id is not null
   and sold_to_channel <> 'bagsakan';

-- 2. No assumed bagsakan capacity ----------------------------------------------
alter table public.bagsakans alter column capacity_tons set default 0;
comment on column public.bagsakans.capacity_tons is
  'Sum of the per-crop 90-day demand a technician recorded (t). '
  '0 = nothing recorded; no capacity is assumed.';

-- 3. Synthetic RSBSA test data is always marked as such -----------------------
do $$
declare
  bad text;
begin
  select string_agg(rsbsa_number || ' [' || source_batch || ']', ', ')
    into bad
    from public.rsbsa_registry
   where (regexp_replace(rsbsa_number, '\D', '', 'g') like '999999%')
         <> (source_batch = 'SYNTHETIC-TEST-DATA');

  if bad is not null then
    raise exception
      'rsbsa_registry rows mix the synthetic test range and batch label: %', bad
      using hint = 'Synthetic numbers (99-99-99-…) must use source_batch '
                   '''SYNTHETIC-TEST-DATA'' and nothing else may. Fix or '
                   'delete these rows, then re-run migration 005.';
  end if;
end;
$$;

alter table public.rsbsa_registry
  drop constraint if exists rsbsa_registry_synthetic_marked;
alter table public.rsbsa_registry
  add constraint rsbsa_registry_synthetic_marked check (
    (regexp_replace(rsbsa_number, '\D', '', 'g') like '999999%')
    = (source_batch = 'SYNTHETIC-TEST-DATA')
  );

-- =============================================================================
-- Read-only review queries (copy and run as needed; nothing below executes).
--
-- Bagsakan-channel reports linked to the hub the old backfill defaulted to:
--   select id, farmer_id, harvested_on, recorded_by, created_at
--     from public.production_reports
--    where sold_to_channel = 'bagsakan'
--      and bagsakan_id = 'b0000000-0000-4000-8000-000000000001'
--    order by created_at;
--
-- Declarations linked to a hub, with who encoded them (null = the farmer):
--   select id, farmer_id, crop_id, planting_date, bagsakan_id, recorded_by,
--          created_at
--     from public.crop_declarations
--    where bagsakan_id is not null
--    order by created_at;
--
-- What step 1 cleared:
--   select * from public.migration_005_cleared_report_hubs order by cleared_at;
-- =============================================================================


-- ############################################################################
-- ## migrations/006_provisional_reference.sql
-- ############################################################################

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


-- ############################################################################
-- ## migrations/008_planting_ids_and_cycles.sql
-- ############################################################################

-- =============================================================================
-- AgriSense — Migration 008: Planting IDs and crop cycles
--
-- Every crop planting a farmer records (a row of public.crop_declarations) gets
--
--   planting_id    PLT-2026-000001. Issued by the database when the row is
--                  inserted, from a per-year counter (YYYY = the year the record
--                  was created, Asia/Manila). Permanent: an edit can never
--                  change it, and a value sent by any client is replaced.
--   cycle_number   1, 2, 3 … the how-many-th time this farmer has planted this
--                  crop on this farm. Issued by the database. Not reset by a
--                  new calendar year.
--
-- Crop ID (crop_id) identifies the crop; Planting ID identifies one planting.
-- A farmer who plants okra three times has one crop_id and three Planting IDs.
--
-- How the requested fields map onto existing columns (nothing is duplicated):
--
--   planting_id            crop_declarations.planting_id      (new)
--   cycle_number           crop_declarations.cycle_number     (new)
--   farmer_id / farm_id / crop_id / planting_date / expected_harvest_date /
--   created_at             crop_declarations, same names
--   area_planted           crop_declarations.area_ha
--   expected_yield         crop_declarations.expected_yield_kg
--   actual_yield           production_reports.actual_yield_kg — one report per
--                          planting (unique on declaration_id), null until the
--                          harvest is reported. Joined in by the
--                          planting_monitor view, never copied, so a new cycle
--                          cannot overwrite an earlier cycle's yield.
--
-- SECURITY. AgriSense uses its own sign-in (the profiles table), not Supabase
-- Auth, and Row Level Security is disabled on every table (see schema.sql).
-- The database cannot tell who is calling, so RLS policies built on
-- auth.uid() would lock every user out; none are added. These rules are
-- enforced by a trigger instead, which holds for every client:
--
--   * planting_id and cycle_number are issued by the database only. A value
--     sent by a client is replaced, and they never change afterwards.
--   * farmer_id cannot change once the planting exists.
--   * a new planting's farm must belong to the farmer it is recorded for.
--
-- Existing plantings are numbered by this migration, oldest first by
-- created_at (Planting IDs) and by planting date (cycles). No row is deleted
-- and no other column is changed.
--
-- The app runs with or without this migration; without it, plantings simply
-- have no Planting ID.
--
-- Run after 007 in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run: numbers already issued are kept and counters do not restart.
-- =============================================================================

begin;

-- 1. Columns -------------------------------------------------------------------
alter table public.crop_declarations
  add column if not exists planting_id  text,
  add column if not exists cycle_number integer;

comment on column public.crop_declarations.planting_id is
  'PLT-YYYY-NNNNNN. Issued by the database on insert (YYYY = year created, '
  'Asia/Manila); never changes. Identifies one planting, unlike crop_id, '
  'which identifies the crop.';
comment on column public.crop_declarations.cycle_number is
  'How many times this farmer has planted this crop on this farm, this one '
  'included. Issued by the database; not reset by a new year.';

-- 2. Where Planting ID numbers come from ---------------------------------------
--
-- One row per year. Taking a number is one atomic upsert that holds the year's
-- row lock until the transaction ends, so two submissions can never get the
-- same number, and a submission that fails gives its number back.
create table if not exists public.planting_id_counters (
  year       integer primary key check (year between 2000 and 9999),
  last_value integer not null check (last_value between 0 and 999999)
);

comment on table public.planting_id_counters is
  'Last Planting ID number issued per year. Used only by next_planting_id(). '
  'Never lower a value: Planting IDs would repeat.';

create or replace function public.next_planting_id(p_year integer)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  n integer;
begin
  insert into public.planting_id_counters as c (year, last_value)
  values (p_year, 1)
  on conflict (year) do update set last_value = c.last_value + 1
  returning c.last_value into n;
  -- The check on last_value stops numbering at 999999 rather than wrapping.
  return 'PLT-' || p_year::text || '-' || lpad(n::text, 6, '0');
end;
$$;

-- 3. Number the plantings that already exist ----------------------------------
--
-- Done before the trigger below exists, and only for rows without a number, so
-- a re-run changes nothing.
drop trigger if exists crop_declarations_identity on public.crop_declarations;

do $$
declare
  r record;
begin
  for r in
    select id,
           extract(year from created_at at time zone 'Asia/Manila')::int as y
      from public.crop_declarations
     where planting_id is null
     order by created_at, id
  loop
    update public.crop_declarations
       set planting_id = public.next_planting_id(r.y)
     where id = r.id;
  end loop;
end $$;

-- Cycles in planting order, after any cycles already numbered.
update public.crop_declarations d
   set cycle_number = n.cycle
  from (
    select x.id,
           coalesce((select max(y.cycle_number)
                       from public.crop_declarations y
                      where y.farmer_id = x.farmer_id
                        and y.farm_id   = x.farm_id
                        and y.crop_id   = x.crop_id), 0)
           + row_number() over (
               partition by x.farmer_id, x.farm_id, x.crop_id
               order by x.planting_date, x.created_at, x.id) as cycle
      from public.crop_declarations x
     where x.cycle_number is null
  ) n
 where n.id = d.id;

-- 4. Constraints ---------------------------------------------------------------
alter table public.crop_declarations
  alter column planting_id  set not null,
  alter column cycle_number set not null;

alter table public.crop_declarations
  drop constraint if exists crop_declarations_planting_id_check;
alter table public.crop_declarations
  add constraint crop_declarations_planting_id_check
  check (planting_id ~ '^PLT-[0-9]{4}-[0-9]{6}$');

alter table public.crop_declarations
  drop constraint if exists crop_declarations_cycle_number_check;
alter table public.crop_declarations
  add constraint crop_declarations_cycle_number_check
  check (cycle_number >= 1);

create unique index if not exists decl_planting_id_uidx
  on public.crop_declarations(planting_id);
-- Backstop for the advisory lock in the trigger: one cycle number per
-- farmer + farm + crop. Also serves the cycle lookups.
create unique index if not exists decl_cycle_uidx
  on public.crop_declarations(farmer_id, farm_id, crop_id, cycle_number);

-- 5. Issue and protect ---------------------------------------------------------
create or replace function public.crop_declarations_identity()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  -- The app saves with an upsert (INSERT ... ON CONFLICT DO UPDATE), which runs
  -- this trigger as INSERT even when the row exists and is about to be updated.
  -- Issuing a number then would waste it, so leave it to the UPDATE run.
  if tg_op = 'INSERT' and exists (
       select 1 from public.crop_declarations d where d.id = new.id) then
    return new;
  end if;

  -- A planting goes on the farmer's own farm. Checked for new plantings and
  -- when a correction moves one to another farm; existing rows are left alone.
  if (tg_op = 'INSERT' or new.farm_id is distinct from old.farm_id)
     and not exists (select 1 from public.farms f
                      where f.id = new.farm_id and f.owner_id = new.farmer_id) then
    raise exception 'Farm % does not belong to farmer %',
      new.farm_id, new.farmer_id
      using errcode = '23514';
  end if;

  if tg_op = 'INSERT' then
    new.planting_id := public.next_planting_id(
      extract(year from now() at time zone 'Asia/Manila')::int);
  else
    if new.farmer_id is distinct from old.farmer_id then
      raise exception 'A planting cannot be moved to another farmer'
        using errcode = '23514';
    end if;

    -- Permanent once issued. A value sent by a client is ignored.
    new.planting_id  := old.planting_id;
    new.cycle_number := old.cycle_number;
  end if;

  -- A new planting, or one corrected to another farm or crop, takes the next
  -- cycle for its farmer + farm + crop. The advisory lock makes concurrent
  -- submissions for the same combination wait for each other until commit,
  -- so they cannot read the same maximum.
  if tg_op = 'INSERT'
     or new.farm_id is distinct from old.farm_id
     or new.crop_id is distinct from old.crop_id then
    perform pg_advisory_xact_lock(hashtextextended(
      'crop_cycle:' || new.farmer_id || ':' || new.farm_id || ':' || new.crop_id,
      0));
    select coalesce(max(d.cycle_number), 0) + 1
      into new.cycle_number
      from public.crop_declarations d
     where d.farmer_id = new.farmer_id
       and d.farm_id   = new.farm_id
       and d.crop_id   = new.crop_id
       and d.id       <> new.id;
  end if;

  return new;
end;
$$;

create trigger crop_declarations_identity
  before insert or update on public.crop_declarations
  for each row execute function public.crop_declarations_identity();

-- 6. What the MAO crop monitoring table reads ----------------------------------
--
-- One row per planting with its farmer, farm, crop and harvest. Read-only.
-- List:    from('planting_monitor').select().order('planting_id')
-- Detail:  from('planting_monitor').select().eq('planting_id', id).single()
create or replace view public.planting_monitor
with (security_invoker = true) as
select
  d.id                    as declaration_id,
  d.planting_id,
  d.cycle_number,
  d.farmer_id,
  btrim(concat_ws(' ', p.first_name, p.middle_name, p.last_name))
                          as farmer_name,
  p.rsbsa_number,
  p.provisional_reference,
  p.contact_number,
  d.farm_id,
  f.barangay              as farm_barangay,
  f.total_area_ha         as farm_total_area_ha,
  f.latitude              as farm_latitude,
  f.longitude             as farm_longitude,
  f.soil_type             as farm_soil_type,
  d.crop_id,
  c.name                  as crop_name,
  d.variety,
  d.barangay,
  d.area_ha               as area_planted_ha,
  d.planting_date,
  d.expected_harvest_date,
  d.expected_yield_kg,
  pr.actual_yield_kg,
  pr.loss_kg,
  pr.harvested_on,
  d.status                as crop_status,
  d.recorded_by,
  d.created_at,
  d.updated_at
from public.crop_declarations d
join public.profiles p                 on p.id = d.farmer_id
left join public.farms f               on f.id = d.farm_id
left join public.crops c               on c.id = d.crop_id
left join public.production_reports pr on pr.declaration_id = d.id;

comment on view public.planting_monitor is
  'One row per planting with its farmer, farm, crop and harvest — the MAO crop '
  'monitoring table and its detail view. Read-only.';

-- 7. Privileges ----------------------------------------------------------------
-- schema.sql grants every table to the app roles by default. The counter and
-- the functions are not for app clients, and the view is read-only.
revoke all on table public.planting_id_counters
  from anon, authenticated, public;
revoke all on function public.next_planting_id(integer)
  from anon, authenticated, public;
revoke all on function public.crop_declarations_identity()
  from anon, authenticated, public;

revoke all on table public.planting_monitor from anon, authenticated, public;
grant select on table public.planting_monitor to anon, authenticated;

commit;

-- Read-only checks after running:
--   select planting_id, cycle_number, farmer_name, crop_name, barangay,
--          area_planted_ha, actual_yield_kg
--     from public.planting_monitor order by planting_id;
--   select * from public.planting_id_counters;


-- ############################################################################
-- ## migrations/009_report_photos_and_calamity_review.sql
-- ############################################################################

-- =============================================================================
-- AgriSense — Migration 009: report photos and calamity review
--
--   1. Storage bucket `report-photos` for the photos farmers attach to calamity
--      reports and farm profiles. The tables already had a `photo_urls` column;
--      until now nothing in the app could fill it.
--   2. calamity_reports.verified_by / verified_at — who moved a report to its
--      current status, and when. `verifier_note` already existed.
--
-- The bucket is public-read (a technician, the MAO and the web portal open the
-- photo by its URL) and limited to 5 MB JPEG/PNG/WebP per file. AgriSense signs
-- in through its own profiles table, not Supabase Auth, so every client is the
-- `anon` role and the policy below cannot tell users apart (see schema.sql);
-- that is the same position every table in this project is in.
--
-- The app runs with or without this migration: without it, a photo that cannot
-- be uploaded stays on the phone and is retried later, and a review is saved
-- without its verified_by / verified_at stamp being readable.
--
-- Run after 008 in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run.
-- =============================================================================

begin;

-- 1. Columns -------------------------------------------------------------------
alter table public.calamity_reports
  add column if not exists verified_by uuid references public.profiles(id),
  add column if not exists verified_at timestamptz;

create index if not exists calamity_status_idx
  on public.calamity_reports(status);

-- 2. Photo bucket --------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'report-photos', 'report-photos', true, 5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
  set public             = excluded.public,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "report photos: anyone can read"   on storage.objects;
drop policy if exists "report photos: anyone can upload" on storage.objects;

create policy "report photos: anyone can read"
  on storage.objects for select
  using (bucket_id = 'report-photos');

create policy "report photos: anyone can upload"
  on storage.objects for insert
  with check (bucket_id = 'report-photos');

commit;


-- Make the API see the new tables and columns right away
notify pgrst, 'reload schema';

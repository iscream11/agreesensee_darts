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

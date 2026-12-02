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

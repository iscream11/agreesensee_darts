-- =============================================================================
-- SYNTHETIC TEST DATA — DEVELOPMENT / TEST SUPABASE PROJECTS ONLY
--
-- Loads six FICTIONAL rows into public.rsbsa_registry so the registration
-- lookup can be tested end to end. They are NOT MAO or government RSBSA
-- records and describe no real person:
--   * every number uses the reserved 99-99-99 prefix. PSGC has no region 99
--     (regions run 01–19), so these numbers cannot collide with, or be taken
--     for, a real RSBSA reference number;
--   * every row is stored with source_batch = 'SYNTHETIC-TEST-DATA', and
--     migration 005 makes the database enforce that pairing;
--   * release builds of the app refuse 99-99-99 numbers, both at lookup and
--     at account creation.
--
-- These are the same records as lib/dev/synthetic_rsbsa_registry.dart, which
-- the app uses offline (demo mode). Remove them with
-- supabase/dev/rsbsa_synthetic_test_data_remove.sql.
-- Full instructions: docs/RSBSA_INTEGRATION.md §7.
--
-- Prerequisites: migrations 004 and 005.
--
-- TO RUN (development project only): delete the two leading dashes from the
-- `set` line below, then Run. Without that line the script stops before
-- changing anything. It also stops if the registry already holds any real
-- (non-synthetic) rows.
-- =============================================================================

-- set agrisense.allow_synthetic_rsbsa = 'on';

do $$
begin
  if coalesce(current_setting('agrisense.allow_synthetic_rsbsa', true), '')
       <> 'on' then
    raise exception 'Synthetic RSBSA test data was NOT loaded.'
      using hint = 'This script is for development/test projects only. '
                   'Uncomment the "set agrisense.allow_synthetic_rsbsa" line '
                   'at the top to confirm, then run it again.';
  end if;

  if exists (select 1 from public.rsbsa_registry
              where source_batch <> 'SYNTHETIC-TEST-DATA') then
    raise exception 'Synthetic RSBSA test data was NOT loaded: this database '
                    'holds MAO RSBSA registry rows.'
      using hint = 'Never mix test data into a real registry. Use a separate '
                   'development project.';
  end if;
end;
$$;

insert into public.rsbsa_registry
  (rsbsa_number, first_name, middle_name, last_name, name_extension,
   contact_number, barangay, farm_barangay, farm_area_ha, source_batch)
values
  -- 1. Complete record: every field filled in.
  ('99-99-99-001-000001', 'Ana', 'Santos', 'Halimbawa', null,
   '0900 000 0001', 'Igpaho', 'Igpaho', 1.25, 'SYNTHETIC-TEST-DATA'),
  -- 2. No contact number on file.
  ('99-99-99-001-000002', 'Benjie', null, 'Pagsubok', null,
   null, 'Male', 'Male', 0.8, 'SYNTHETIC-TEST-DATA'),
  -- 3. No farm area on file.
  ('99-99-99-001-000003', 'Carmela', 'Diaz', 'Sampol', null,
   '0900 000 0003', 'Bacan', 'Bacan', null, 'SYNTHETIC-TEST-DATA'),
  -- 4. Name extension; parcel in another barangay; barangay written the way
  --    an export might ("Brgy. Zone I").
  ('99-99-99-001-000004', 'Dionisio', null, 'Halimbawa', 'Jr.',
   '0900 000 0004', 'Brgy. Zone I', 'Adgao', 2.0, 'SYNTHETIC-TEST-DATA'),
  -- 5. Barangay that is not on the municipality's list; no farm barangay.
  ('99-99-99-001-000005', 'Erlinda', null, 'Pagsubok', null,
   '0900 000 0005', 'Sitio Walang Ganito', null, 0.5, 'SYNTHETIC-TEST-DATA'),
  -- 6. Name only.
  ('99-99-99-001-000006', 'Fernando', null, 'Sampol', null,
   null, null, null, null, 'SYNTHETIC-TEST-DATA')
on conflict (rsbsa_number) do update
  set first_name     = excluded.first_name,
      middle_name    = excluded.middle_name,
      last_name      = excluded.last_name,
      name_extension = excluded.name_extension,
      contact_number = excluded.contact_number,
      barangay       = excluded.barangay,
      farm_barangay  = excluded.farm_barangay,
      farm_area_ha   = excluded.farm_area_ha,
      source_batch   = excluded.source_batch,
      imported_at    = now();

-- What is now loaded (99-99-99-001-000099 is deliberately absent, for testing
-- the "not found" path):
select rsbsa_number, first_name, last_name, source_batch, imported_at
  from public.rsbsa_registry
 where source_batch = 'SYNTHETIC-TEST-DATA'
 order by rsbsa_number;

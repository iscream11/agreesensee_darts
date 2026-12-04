-- =============================================================================
-- SYNTHETIC TEST DATA — DEVELOPMENT / TEST SUPABASE PROJECTS ONLY
--
-- Loads 49 FICTIONAL rows into public.rsbsa_registry so the registration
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
-- the app uses offline (demo mode). Change both files together:
-- test/rsbsa_lookup_test.dart fails if they differ. Remove the rows with
-- supabase/dev/rsbsa_synthetic_test_data_remove.sql.
-- Full instructions: docs/RSBSA_INTEGRATION.md §7.
--
-- Prerequisites: migrations 004 and 005, and supabase/seed.sql for the last
-- three rows, whose numbers belong to accounts it seeds.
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
   null, null, null, null, 'SYNTHETIC-TEST-DATA'),

  -- 7–46. More of the same shapes, so there are enough farmers to register.
  -- Rows without a comment lack only a name extension and, in about half of
  -- them, a middle name.
  ('99-99-99-001-000007', 'Gemma', null, 'Halimbawa', null,
   '0900 000 0007', 'Adgao', 'Adgao', 0.5, 'SYNTHETIC-TEST-DATA'),
  -- 8. No contact number.
  ('99-99-99-001-000008', 'Herminia', 'Prueba', 'Pagsubok', null,
   null, 'Ago', 'Ago', 0.75, 'SYNTHETIC-TEST-DATA'),
  -- 9. No farm area.
  ('99-99-99-001-000009', 'Isagani', null, 'Sampol', null,
   '0900 000 0009', 'Ambarihon', 'Ambarihon', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000010', 'Josefina', 'Halimbawa', 'Prueba', null,
   '0900 000 0010', 'Ayubo', 'Ayubo', 1.2, 'SYNTHETIC-TEST-DATA'),
  -- 11. Barangay not on the municipality's list; no farm barangay.
  ('99-99-99-001-000011', 'Karen', null, 'Modelo', null,
   '0900 000 0011', 'Sitio Halimbawa', null, 1.5, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000012', 'Lorenzo', 'Sampol', 'Halimbawa', null,
   '0900 000 0012', 'Bagunanay', 'Bagunanay', 0.6, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000013', 'Marites', null, 'Pagsubok', null,
   '0900 000 0013', 'Badiang', 'Badiang', 1.8, 'SYNTHETIC-TEST-DATA'),
  -- 14. Name extension; no contact number.
  ('99-99-99-001-000014', 'Nestor', 'Modelo', 'Sampol', 'Sr.',
   null, 'Balicua', 'Balicua', 0.9, 'SYNTHETIC-TEST-DATA'),
  -- 15. No farm area.
  ('99-99-99-001-000015', 'Ofelia', null, 'Prueba', null,
   '0900 000 0015', 'Bantayanan', 'Bantayanan', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000016', 'Pablo', 'Pagsubok', 'Modelo', null,
   '0900 000 0016', 'Zone I (Poblacion)', 'Zone I (Poblacion)', 1.1, 'SYNTHETIC-TEST-DATA'),
  -- 17. Parcel in another barangay.
  ('99-99-99-001-000017', 'Rosalinda', null, 'Halimbawa', null,
   '0900 000 0017', 'Zone II (Poblacion)', 'Talento', 1.35, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000018', 'Susana', 'Prueba', 'Pagsubok', null,
   '0900 000 0018', 'Zone III (Poblacion)', 'Zone III (Poblacion)', 0.8, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000019', 'Tomas', null, 'Sampol', null,
   '0900 000 0019', 'Batga', 'Batga', 1.6, 'SYNTHETIC-TEST-DATA'),
  -- 20. Name extension; no contact number.
  ('99-99-99-001-000020', 'Vicente', 'Halimbawa', 'Prueba', 'III',
   null, 'Bato', 'Bato', 0.5, 'SYNTHETIC-TEST-DATA'),
  -- 21. No farm area.
  ('99-99-99-001-000021', 'Wilma', null, 'Modelo', null,
   '0900 000 0021', 'Bikil', 'Bikil', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000022', 'Yolanda', 'Sampol', 'Halimbawa', null,
   '0900 000 0022', 'Boloc', 'Boloc', 1.0, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000023', 'Zenaida', null, 'Pagsubok', null,
   '0900 000 0023', 'Bondoc', 'Bondoc', 1.2, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000024', 'Alfredo', 'Modelo', 'Sampol', null,
   '0900 000 0024', 'Borong', 'Borong', 1.5, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000025', 'Bernadette', null, 'Prueba', null,
   '0900 000 0025', 'Buenavista', 'Buenavista', 0.6, 'SYNTHETIC-TEST-DATA'),
  -- 26. No contact number.
  ('99-99-99-001-000026', 'Cesar', 'Pagsubok', 'Modelo', null,
   null, 'Cadabdab', 'Cadabdab', 1.8, 'SYNTHETIC-TEST-DATA'),
  -- 27. No farm area.
  ('99-99-99-001-000027', 'Dolores', null, 'Halimbawa', null,
   '0900 000 0027', 'Daga-ay', 'Daga-ay', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000028', 'Eduardo', 'Prueba', 'Pagsubok', null,
   '0900 000 0028', 'Desposorio', 'Desposorio', 2.0, 'SYNTHETIC-TEST-DATA'),
  -- 29. Barangay and farm barangay not on the municipality's list.
  ('99-99-99-001-000029', 'Florencia', null, 'Sampol', null,
   '0900 000 0029', 'Purok Pagsubok', 'Purok Pagsubok', 1.1, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000030', 'Gregorio', 'Halimbawa', 'Prueba', null,
   '0900 000 0030', 'Igdampog Norte', 'Igdampog Norte', 1.35, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000031', 'Hernando', null, 'Modelo', null,
   '0900 000 0031', 'Igdampog Sur', 'Igdampog Sur', 0.8, 'SYNTHETIC-TEST-DATA'),
  -- 32. No contact number.
  ('99-99-99-001-000032', 'Isidro', 'Sampol', 'Halimbawa', null,
   null, 'Igtuble', 'Igtuble', 1.6, 'SYNTHETIC-TEST-DATA'),
  -- 33. No farm area.
  ('99-99-99-001-000033', 'Jaime', null, 'Pagsubok', null,
   '0900 000 0033', 'Ingay', 'Ingay', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000034', 'Leonora', 'Modelo', 'Sampol', null,
   '0900 000 0034', 'Isauan', 'Isauan', 0.75, 'SYNTHETIC-TEST-DATA'),
  -- 35. Parcel in another barangay.
  ('99-99-99-001-000035', 'Melchor', null, 'Prueba', null,
   '0900 000 0035', 'Jolason', 'Victoria', 1.0, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000036', 'Norma', 'Pagsubok', 'Modelo', null,
   '0900 000 0036', 'La-ag', 'La-ag', 1.2, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000037', 'Oscar', null, 'Halimbawa', null,
   '0900 000 0037', 'Lanag Norte', 'Lanag Norte', 1.5, 'SYNTHETIC-TEST-DATA'),
  -- 38. No contact number.
  ('99-99-99-001-000038', 'Perla', 'Prueba', 'Pagsubok', null,
   null, 'Lanag Sur', 'Lanag Sur', 0.6, 'SYNTHETIC-TEST-DATA'),
  -- 39. Name extension; no farm area.
  ('99-99-99-001-000039', 'Ricardo', null, 'Sampol', 'Jr.',
   '0900 000 0039', 'Mayang', 'Mayang', null, 'SYNTHETIC-TEST-DATA'),
  -- 40. No farm barangay: the residence must not be used in its place.
  ('99-99-99-001-000040', 'Salvador', 'Halimbawa', 'Prueba', null,
   '0900 000 0040', 'Molina', null, 0.9, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000041', 'Teodora', null, 'Modelo', null,
   '0900 000 0041', 'Morcillas', 'Morcillas', 2.0, 'SYNTHETIC-TEST-DATA'),
  -- 42. No residence: the farm barangay must not be used in its place.
  ('99-99-99-001-000042', 'Virginia', 'Sampol', 'Halimbawa', null,
   '0900 000 0042', null, 'Nagba', 1.1, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000043', 'Amelia', null, 'Pagsubok', null,
   '0900 000 0043', 'Navillan', 'Navillan', 1.35, 'SYNTHETIC-TEST-DATA'),
  -- 44. No contact number.
  ('99-99-99-001-000044', 'Danilo', 'Modelo', 'Sampol', null,
   null, 'Pinamacalan', 'Pinamacalan', 0.8, 'SYNTHETIC-TEST-DATA'),
  -- 45. No farm area.
  ('99-99-99-001-000045', 'Estrella', null, 'Prueba', null,
   '0900 000 0045', 'San Jose', 'San Jose', null, 'SYNTHETIC-TEST-DATA'),
  ('99-99-99-001-000046', 'Ignacio', 'Pagsubok', 'Modelo', null,
   '0900 000 0046', 'Sibucauan', 'Sibucauan', 0.5, 'SYNTHETIC-TEST-DATA'),

  -- 47–49. Numbers that accounts seeded by supabase/seed.sql already hold, for
  -- testing duplicate prevention. Looking one up must answer "already
  -- registered" and never show the row below. Without seed.sql the numbers are
  -- free and the lookup returns the row; do not register them then, or seed.sql
  -- cannot create its own accounts later.
  -- 47. The number of Juan Dela Cruz (farmer@agrisense.ph), verified.
  ('99-99-99-002-000123', 'Luzviminda', null, 'Halimbawa', null,
   '0900 000 0047', 'Singon', 'Singon', 1.25, 'SYNTHETIC-TEST-DATA'),
  -- 48. The number of seeded member 1, verified.
  ('99-99-99-002-200001', 'Milagros', null, 'Pagsubok', null,
   '0900 000 0048', 'Tabat', 'Tabat', 0.7, 'SYNTHETIC-TEST-DATA'),
  -- 49. The number of seeded member 8, pending verification.
  ('99-99-99-002-200008', 'Rolando', null, 'Sampol', null,
   '0900 000 0049', 'Tagpu-an', 'Tagpu-an', 1.75, 'SYNTHETIC-TEST-DATA')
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

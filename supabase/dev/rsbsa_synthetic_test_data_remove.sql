-- =============================================================================
-- Removes the SYNTHETIC RSBSA test data loaded by rsbsa_synthetic_test_data.sql
--
-- Deletes only registry rows in the reserved 99-99-99 test range or the
-- 'SYNTHETIC-TEST-DATA' batch. Real registry rows are never touched.
-- Safe to re-run. See docs/RSBSA_INTEGRATION.md §7.
-- =============================================================================

-- 1. Synthetic registry rows ---------------------------------------------------
delete from public.rsbsa_registry
 where source_batch = 'SYNTHETIC-TEST-DATA'
    or regexp_replace(rsbsa_number, '\D', '', 'g') like '999999%';

-- Should return 0:
select count(*) as synthetic_registry_rows_left
  from public.rsbsa_registry
 where source_batch = 'SYNTHETIC-TEST-DATA'
    or regexp_replace(rsbsa_number, '\D', '', 'g') like '999999%';

-- 2. Accounts that use a synthetic number --------------------------------------
-- Listed for review, NOT deleted. Two kinds can appear:
--   99-99-99-001-…  accounts registered while testing the lookup;
--   99-99-99-002-…  the fictional demo accounts created by supabase/seed.sql.
select id, role, first_name, last_name, email, rsbsa_number, verification,
       created_at
  from public.profiles
 where regexp_replace(coalesce(rsbsa_number, ''), '\D', '', 'g')
       like '999999%'
 order by rsbsa_number;

-- To delete the accounts registered while testing the lookup (99-99-99-001-…)
-- together with every row schema.sql links to them with ON DELETE CASCADE
-- (their farms, crop declarations, production reports and other records they
-- own), delete the leading dashes from the next two lines and run them:
-- delete from public.profiles
--  where regexp_replace(coalesce(rsbsa_number, ''), '\D', '', 'g') like '999999001%';

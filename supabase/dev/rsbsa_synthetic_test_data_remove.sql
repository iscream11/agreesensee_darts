-- =============================================================================
-- Removes the SYNTHETIC RSBSA test data loaded by rsbsa_synthetic_test_data.sql
--
-- Deletes only registry rows in the reserved 99-99-99 test range or the
-- 'SYNTHETIC-TEST-DATA' batch: all 49 rows, including the three whose numbers
-- belong to seeded demo accounts. Those accounts are NOT deleted, and neither
-- is any other account. Real registry rows are never touched.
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
-- Listed for review, NOT deleted. The "origin" column tells the two kinds apart:
--   seeded demo account   created by supabase/seed.sql, which gives its accounts
--                         fixed ids (a0000000-… and b1000000-…). Keep these.
--   registered in testing anything else: accounts made while trying the lookup.
--
-- Accounts with a provisional reference (PROV-…) are not listed. They have no
-- synthetic number, and a real farmer without an RSBSA number has one too.
select case
         when id::text like 'a0000000-0000-4000-8000-%'
           or id::text like 'b1000000-0000-4000-8000-%'
         then 'seeded demo account'
         else 'registered in testing'
       end as origin,
       id, role, first_name, last_name, email, rsbsa_number, verification,
       created_at
  from public.profiles
 where regexp_replace(coalesce(rsbsa_number, ''), '\D', '', 'g')
       like '999999%'
 order by origin, rsbsa_number;

-- To delete the accounts registered while testing the lookup (99-99-99-001-…)
-- together with every row schema.sql links to them with ON DELETE CASCADE
-- (their farms, crop declarations, production reports and other records they
-- own), delete the leading dashes from the next lines and run them. The seeded
-- demo accounts are excluded twice: their numbers are 99-99-99-002-…, and their
-- ids are left out explicitly.
-- delete from public.profiles
--  where regexp_replace(coalesce(rsbsa_number, ''), '\D', '', 'g')
--        like '999999001%'
--    and id::text not like 'a0000000-0000-4000-8000-%'
--    and id::text not like 'b1000000-0000-4000-8000-%';

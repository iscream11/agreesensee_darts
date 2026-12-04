-- =============================================================================
-- AgriSense — Migration 007: one logbook entry per crop calendar activity
--
-- Ticking an activity on the crop calendar writes a logbook entry. The columns
-- for that already exist (migration 002):
--   planned_activities.status / completed_on   done, and the date it was done
--   planned_activities.logbook_entry_id        the entry it wrote
--   logbook_entries.planned_activity_id        the activity it came from
--
-- This migration makes the database refuse a second entry for the same activity
-- (two taps, or two devices), and repairs links that earlier versions of the
-- app lost when a planting date was changed.
--
-- No logbook entry is deleted. Where one activity already has several entries,
-- one keeps the link and the others stay in the logbook as ordinary entries.
--
-- The app runs without this migration, but then only the app itself guards
-- against duplicates.
--
-- Run after 002 in Supabase Dashboard -> SQL Editor -> New Query -> Run. Safe to
-- re-run.
-- =============================================================================

begin;

-- 1. Several entries for one activity: the one the activity names keeps the link
update public.logbook_entries l
   set planned_activity_id = null
  from public.planned_activities p
 where l.planned_activity_id = p.id
   and p.logbook_entry_id is not null
   and p.logbook_entry_id <> l.id;

-- ... and if the activity names none, the first one recorded does.
update public.logbook_entries l
   set planned_activity_id = null
  from (
    select id, row_number() over (
             partition by planned_activity_id order by created_at, id) as n
      from public.logbook_entries
     where planned_activity_id is not null
  ) d
 where d.id = l.id
   and d.n > 1;

-- 2. Links lost on the logbook side -------------------------------------------
update public.logbook_entries l
   set planned_activity_id = p.id
  from public.planned_activities p
 where p.logbook_entry_id = l.id
   and l.planned_activity_id is null;

-- 3. From now on, at most one -------------------------------------------------
create unique index if not exists logbook_planned_unique
  on public.logbook_entries(planned_activity_id)
  where planned_activity_id is not null;

commit;

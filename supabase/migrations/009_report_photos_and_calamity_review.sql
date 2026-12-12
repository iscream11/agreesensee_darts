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

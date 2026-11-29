-- =============================================================================
-- AgriSense — Migration 003: Bagsakan hubs & Technician mobile field recording
--
-- Run this in your Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe and idempotent to re-run at any time.
-- =============================================================================

create extension if not exists "pgcrypto";

-- 1. Create the Bagsakan (trading post / drop-off hub) table ------------------
create table if not exists public.bagsakans (
  id                uuid primary key default gen_random_uuid(),
  name              text not null,
  barangay          text not null,
  contact_person    text,
  contact_number    text,
  capacity_tons     numeric not null default 50,
  crop_demand_tons  jsonb not null default '{}'::jsonb,
  created_by        uuid,
  notes             text,
  created_at        timestamptz not null default now()
);
create index if not exists bagsakans_barangay_idx on public.bagsakans(barangay);

-- 2. Add bagsakan & technician tracking columns to profiles, declarations,
--    and production_reports ---------------------------------------------------
alter table public.profiles
  add column if not exists default_bagsakan_id uuid
    references public.bagsakans(id) on delete set null;

alter table public.crop_declarations
  add column if not exists bagsakan_id uuid
    references public.bagsakans(id) on delete set null,
  add column if not exists recorded_by uuid;
-- Drop second FK to profiles if created, so the Web Portal's PostgREST
-- `.select('..., profiles(...)')` embed never fails with PGRST201 ambiguity.
alter table public.crop_declarations
  drop constraint if exists crop_declarations_recorded_by_fkey;
create index if not exists decl_bagsakan_idx
  on public.crop_declarations(bagsakan_id);

alter table public.production_reports
  add column if not exists bagsakan_id uuid
    references public.bagsakans(id) on delete set null,
  add column if not exists recorded_by uuid;
alter table public.production_reports
  drop constraint if exists production_reports_recorded_by_fkey;
create index if not exists production_bagsakan_idx
  on public.production_reports(bagsakan_id);

-- 3. Disable RLS & grant permissions (matches existing custom-auth setup) -----
alter table public.bagsakans disable row level security;
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.bagsakans to anon, authenticated;

-- 4. Seed initial Bagsakan hubs (from Technician interviews) ------------------
insert into public.bagsakans
  (id, name, barangay, contact_person, contact_number, capacity_tons, crop_demand_tons, notes, created_at)
values
  ('b0000000-0000-4000-8000-000000000001',
   'Tubungan Municipal Bagsakan', 'Zone I (Poblacion)',
   'Nester T. Tabalina', '0917 555 0210', 85,
   '{"ampalaya": 14, "eggplant": 18, "okra": 12, "string_beans": 10, "tomato": 12, "squash": 10, "corn": 5, "pechay": 4}'::jsonb,
   'Primary municipal bagsakan operating Tuesday and Friday market days.',
   now() - interval '300 days'),
  ('b0000000-0000-4000-8000-000000000002',
   'Guimbal Coastal Trading Post', 'Zone I (Poblacion)',
   'Ramoncito Garin', '0918 555 0344', 65,
   '{"ampalaya": 10, "eggplant": 14, "okra": 8, "string_beans": 8, "tomato": 10, "squash": 8, "corn": 4, "pechay": 3}'::jsonb,
   'Regional consolidator hub serving southern Iloilo coastal towns.',
   now() - interval '250 days'),
  ('b0000000-0000-4000-8000-000000000003',
   'Iloilo Terminal Market (Super) Bagsakan', 'Zone I (Poblacion)',
   'Consolidators Desk', '0919 555 0899', 140,
   '{"ampalaya": 18, "eggplant": 24, "okra": 16, "string_beans": 15, "tomato": 22, "squash": 20, "corn": 15, "pechay": 10}'::jsonb,
   'Main provincial wholesale terminal where upland vegetable bulk deliveries land.',
   now() - interval '240 days')
on conflict (id) do update
  set name             = excluded.name,
      capacity_tons    = excluded.capacity_tons,
      crop_demand_tons = excluded.crop_demand_tons;

-- 5. Backfill existing production_reports & declarations to link with Bagsakans
update public.production_reports
   set bagsakan_id = 'b0000000-0000-4000-8000-000000000001'
 where bagsakan_id is null
   and sold_to_channel = 'bagsakan';

update public.production_reports
   set bagsakan_id = 'b0000000-0000-4000-8000-000000000003'
 where bagsakan_id is null
   and sold_to_channel = 'direct_market';

update public.production_reports
   set bagsakan_id = 'b0000000-0000-4000-8000-000000000002'
 where bagsakan_id is null
   and sold_to_channel = 'neighbouring_municipality';

-- Set each farmer's default_bagsakan_id from their latest production report
update public.profiles p
   set default_bagsakan_id = sub.bagsakan_id
  from (
    select distinct on (farmer_id) farmer_id, bagsakan_id
      from public.production_reports
     where bagsakan_id is not null
     order by farmer_id, harvested_on desc
  ) sub
 where p.id = sub.farmer_id
   and p.default_bagsakan_id is null;

-- Backfill standing declarations with the farmer's expected bagsakan
update public.crop_declarations d
   set bagsakan_id = coalesce(p.default_bagsakan_id, 'b0000000-0000-4000-8000-000000000001')
  from public.profiles p
 where d.farmer_id = p.id
   and d.bagsakan_id is null;

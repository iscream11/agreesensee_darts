-- =============================================================================
-- AgriSense — Integrated Agricultural Decision Support System (IADSS)
-- Supabase / PostgreSQL schema (Third Normal Form) — ALL PORTALS
--
-- Authentication: custom (profiles table with plain-text password column).
-- Supabase Auth (auth.users) is NOT used; the Flutter app queries
-- profiles WHERE email=? AND password=? directly via the anon key.
--
-- Row Level Security is DISABLED on all tables. Access is governed at the
-- application layer (the anon key is used for all requests; only authorised
-- portals are distributed). Explicit GRANTs ensure the anon role can read
-- and write every table.
--
-- Idempotent: safe to re-run.
-- =============================================================================

-- Extensions ------------------------------------------------------------------
create extension if not exists "pgcrypto";   -- gen_random_uuid()

-- Enumerated types ------------------------------------------------------------
do $$ begin
  create type user_role as enum
    ('farmer','cooperative','mao','technician','baw');
exception when duplicate_object then null; end $$;

-- A declaration is a record of intent, not an application: the MAO has no
-- authority over what a farmer plants on their own land, so there is no
-- approval chain. Databases created before this change are converted by
-- supabase/migrations/002_adviser_revisions.sql.
do $$ begin
  create type declaration_status as enum ('active','harvested','cancelled');
exception when duplicate_object then null; end $$;

do $$ begin
  create type expense_category as enum
    ('seed','fertilizer','labor','irrigation','transport',
     'pesticide','equipment','other');
exception when duplicate_object then null; end $$;

do $$ begin
  create type calamity_type as enum
    ('typhoon','flood','drought','pest','disease','landslide','other');
exception when duplicate_object then null; end $$;

do $$ begin
  create type verification_status as enum
    ('submitted','under_review','verified','endorsed','declined');
exception when duplicate_object then null; end $$;

do $$ begin
  create type activity_type as enum
    ('land_prep','planting','fertilizing','irrigation','weeding',
     'pest_control','scouting','harvesting','other');
exception when duplicate_object then null; end $$;

do $$ begin
  create type account_verification as enum
    ('unverified','pending','verified','rejected');
exception when duplicate_object then null; end $$;

do $$ begin
  create type planned_activity_status as enum ('pending','done','skipped');
exception when duplicate_object then null; end $$;

do $$ begin
  create type buyer_type as enum
    ('bagsakan','institutional','processor','trader','retail');
exception when duplicate_object then null; end $$;

do $$ begin
  create type sales_channel as enum
    ('bagsakan','cooperative','trader','direct_market',
     'neighbouring_municipality','own_consumption','other');
exception when duplicate_object then null; end $$;

-- =============================================================================
-- Governance & support
-- =============================================================================

create table if not exists public.cooperatives (
  id                      uuid primary key default gen_random_uuid(),
  name                    text not null,
  barangay                text not null,
  contact_person          text,
  contact_number          text,
  member_count            integer not null default 0,
  buy_back_capacity_tons  numeric,
  created_at              timestamptz not null default now()
);

-- Bagsakan / trading posts (registered by Technicians / MAO from farmer interviews)
create table if not exists public.bagsakans (
  id                uuid primary key default gen_random_uuid(),
  name              text not null,
  barangay          text not null,
  contact_person    text,
  contact_number    text,
  capacity_tons     numeric not null default 0,  -- 0 = not recorded
  crop_demand_tons  jsonb not null default '{}'::jsonb,
  created_by        uuid,
  notes             text,
  created_at        timestamptz not null default now()
);
create index if not exists bagsakans_barangay_idx on public.bagsakans(barangay);

-- User accounts (replaces auth.users + profiles; password stored as plain text
-- for thesis-project simplicity). Email is the login identifier.
create table if not exists public.profiles (
  id              uuid primary key default gen_random_uuid(),
  email           text not null,
  password        text not null default '',
  -- Stored in parts so names can be matched against the MAO's RSBSA roster
  -- and sorted properly in the cooperative portal.
  first_name      text not null,
  middle_name     text,
  last_name       text not null,
  full_name       text,          -- legacy; kept for older clients
  username        text,
  role            user_role not null default 'farmer',
  contact_number  text,
  barangay        text,
  cooperative_id  uuid references public.cooperatives(id) on delete set null,
  avatar_url      text,
  -- Residency proof: the national farmer-registry ID, confirmed against the
  -- municipal roster by a cooperative officer or technician.
  rsbsa_number    text,
  -- Provisional reference — not an RSBSA number. Issued by the trigger below to
  -- a farmer registered without one; null whenever rsbsa_number is set.
  provisional_reference text,
  verification    account_verification not null default 'unverified',
  verified_by     uuid references public.profiles(id),
  verified_at     timestamptz,
  default_bagsakan_id uuid references public.bagsakans(id) on delete set null,
  created_at      timestamptz not null default now()
);
create unique index if not exists profiles_email_uidx on public.profiles(lower(email));
create unique index if not exists profiles_username_uidx
  on public.profiles(lower(username)) where username is not null;
create index if not exists profiles_rsbsa_idx
  on public.profiles(rsbsa_number) where rsbsa_number is not null;

-- Provisional references (PROV-000001) for farmers without an RSBSA number.
-- Same definitions as supabase/migrations/006_provisional_reference.sql, which
-- explains them; the trigger is in the Triggers section below.
alter table public.profiles
  add column if not exists provisional_reference text;
create sequence if not exists public.provisional_reference_seq
  as integer minvalue 1 maxvalue 999999 start with 1 no cycle;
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

-- Farm profiling (Phase 1) ----------------------------------------------------
create table if not exists public.farms (
  id                   uuid primary key default gen_random_uuid(),
  owner_id             uuid not null references public.profiles(id) on delete cascade,
  -- DEPRECATED: a farmer identifies land by where it is and how big it is,
  -- so the client derives a label from barangay and area instead.
  name                 text,
  barangay             text not null,
  total_area_ha        numeric not null,
  latitude             numeric,
  longitude            numeric,
  soil_type            text,
  previous_crops       text[] not null default '{}',
  previous_activities  text,
  photo_urls           text[] not null default '{}',
  created_at           timestamptz not null default now()
);
create index if not exists farms_owner_idx on public.farms(owner_id);

-- Reference crops (agronomic + economic baselines) ----------------------------
create table if not exists public.crops (
  id                    text primary key,
  name                  text not null,
  category              text,
  suitable_seasons      text[] not null default '{}',
  growth_duration_days  integer not null,
  baseline_yield_per_ha numeric not null,
  unit                  text not null default 'kg',
  baseline_price_per_kg numeric not null,
  projected_demand_tons numeric not null,
  companions            text[] not null default '{}',
  land_suitability      numeric not null default 0.8
);

-- Crop declarations / farming projects (Phase 2) ------------------------------
create table if not exists public.crop_declarations (
  id                     uuid primary key default gen_random_uuid(),
  farmer_id              uuid not null references public.profiles(id) on delete cascade,
  farm_id                uuid not null references public.farms(id) on delete cascade,
  crop_id                text not null references public.crops(id),
  variety                text not null,
  area_ha                numeric not null,
  planting_date          date not null,   -- transplant / direct-sowing date
  seedling_sowing_date   date,            -- seedbed date; NULL if direct-seeded
  expected_harvest_date  date not null,
  -- System-derived from calibrated yield x area x barangay suitability.
  -- Farmers are no longer asked to guess these.
  expected_yield_kg      numeric not null,
  projected_price_per_kg numeric,
  barangay               text not null,
  status                 declaration_status not null default 'active',
  companion_crop_ids     text[] not null default '{}',
  -- The verdict the app showed before the farmer committed, so the study can
  -- report whether advice was followed: low | caution | high.
  risk_at_declaration    text,
  -- Expected drop-off bagsakan (inferred from farmer's previous harvest drop-off
  -- or selected during declaration) and technician/MAO who encoded it if any.
  bagsakan_id            uuid references public.bagsakans(id) on delete set null,
  recorded_by            uuid,
  notes                  text,
  reviewer_note          text,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);
create index if not exists decl_farmer_idx   on public.crop_declarations(farmer_id);
create index if not exists decl_crop_idx      on public.crop_declarations(crop_id);
create index if not exists decl_barangay_idx  on public.crop_declarations(barangay);
create index if not exists decl_status_idx    on public.crop_declarations(status);
create index if not exists decl_bagsakan_idx  on public.crop_declarations(bagsakan_id);

-- Validation audit trail (web portal) -----------------------------------------
-- RETIRED. The BAW -> Technician -> MAO approval chain was removed: the MAO has
-- no authority over what a farmer plants on their own land. The table is kept
-- so existing audit history is not destroyed, but nothing writes to it, and the
-- status columns are plain text since the retired enum values no longer exist.
create table if not exists public.declaration_reviews (
  id             uuid primary key default gen_random_uuid(),
  declaration_id uuid not null references public.crop_declarations(id) on delete cascade,
  reviewer_id    uuid not null references public.profiles(id),
  reviewer_role  user_role not null,
  from_status    text,
  to_status      text not null,
  note           text,
  created_at     timestamptz not null default now()
);
create index if not exists reviews_decl_idx on public.declaration_reviews(declaration_id);

-- Economic tracking (Objective 2) ---------------------------------------------
-- A cost is almost always incurred *doing* something, so an expense normally
-- carries the logbook entry that produced it (see logbook_entry_id). They are
-- written together by the client and must not be entered twice.
create table if not exists public.expenses (
  id              uuid primary key default gen_random_uuid(),
  declaration_id  uuid not null references public.crop_declarations(id) on delete cascade,
  farmer_id       uuid not null references public.profiles(id) on delete cascade,
  category        expense_category not null,
  description     text not null,
  amount          numeric not null check (amount >= 0),
  incurred_on     date not null,
  -- FK added after logbook_entries exists (the two tables reference each other).
  logbook_entry_id uuid,
  created_at      timestamptz not null default now()
);
create index if not exists expenses_decl_idx    on public.expenses(declaration_id);
create index if not exists expenses_logbook_idx on public.expenses(logbook_entry_id);

create table if not exists public.production_reports (
  id                  uuid primary key default gen_random_uuid(),
  declaration_id      uuid not null references public.crop_declarations(id) on delete cascade,
  farmer_id           uuid not null references public.profiles(id) on delete cascade,
  actual_yield_kg     numeric not null,
  actual_price_per_kg numeric not null,
  harvested_on        date not null,
  loss_kg             numeric not null default 0,
  -- Without this the municipality can see what was planted but not where
  -- the supply went, which is the gap the MAO portal has to close.
  sold_to_channel     sales_channel not null default 'bagsakan',
  buyer_name          text,
  bagsakan_id         uuid references public.bagsakans(id) on delete set null,
  recorded_by         uuid,
  notes               text,
  created_at          timestamptz not null default now()
);
create unique index if not exists prod_decl_uidx
  on public.production_reports(declaration_id);
create index if not exists production_channel_idx
  on public.production_reports(sold_to_channel);
create index if not exists production_bagsakan_idx
  on public.production_reports(bagsakan_id);

-- Digital logbook & incident reporting (Objective 4) --------------------------
create table if not exists public.logbook_entries (
  id              uuid primary key default gen_random_uuid(),
  farmer_id       uuid not null references public.profiles(id) on delete cascade,
  declaration_id  uuid references public.crop_declarations(id) on delete set null,
  activity        activity_type not null,
  title           text not null,
  performed_on    date not null,
  details         text,
  input_used      text,
  quantity        numeric,
  unit            text,
  -- Cost incurred performing this activity. When set, expense_id points at
  -- the paired ledger row: the activity and the money it cost are one
  -- record, entered once.
  cost            numeric,
  expense_id      uuid references public.expenses(id) on delete set null,
  planned_activity_id uuid,
  created_at      timestamptz not null default now()
);
create index if not exists logbook_farmer_idx  on public.logbook_entries(farmer_id);
create index if not exists logbook_expense_idx on public.logbook_entries(expense_id);

-- Crop calendar: the crop's agronomic protocol expanded against a real
-- planting date. Confirming an entry writes a logbook row (and its expense).
create table if not exists public.planned_activities (
  id                   uuid primary key default gen_random_uuid(),
  declaration_id       uuid not null
                         references public.crop_declarations(id) on delete cascade,
  farmer_id            uuid not null
                         references public.profiles(id) on delete cascade,
  activity             activity_type not null,
  title                text not null,
  scheduled_on         date not null,
  days_after_planting  integer not null,   -- negative for nursery / land prep
  suggested_input      text,
  suggested_qty_per_ha numeric,
  unit                 text,
  status               planned_activity_status not null default 'pending',
  logbook_entry_id     uuid references public.logbook_entries(id) on delete set null,
  completed_on         date,
  created_at           timestamptz not null default now()
);
create index if not exists planned_farmer_idx on public.planned_activities(farmer_id);
create index if not exists planned_decl_idx   on public.planned_activities(declaration_id);
create index if not exists planned_due_idx    on public.planned_activities(scheduled_on)
  where status = 'pending';

do $$ begin
  alter table public.logbook_entries
    add constraint logbook_planned_fk
    foreign key (planned_activity_id)
    references public.planned_activities(id) on delete set null;
exception when duplicate_object then null; end $$;

-- One scheduled operation has at most one logbook entry, however many times or
-- on however many devices it is ticked.
create unique index if not exists logbook_planned_unique
  on public.logbook_entries(planned_activity_id)
  where planned_activity_id is not null;

-- Completes the expenses <-> logbook_entries pair now that both tables exist.
do $$ begin
  alter table public.expenses
    add constraint expenses_logbook_fk
    foreign key (logbook_entry_id)
    references public.logbook_entries(id) on delete set null;
exception when duplicate_object then null; end $$;

create table if not exists public.calamity_reports (
  id                   uuid primary key default gen_random_uuid(),
  farmer_id            uuid not null references public.profiles(id) on delete cascade,
  declaration_id       uuid references public.crop_declarations(id) on delete set null,
  crop_id              text,
  barangay             text not null,
  type                 calamity_type not null,
  occurred_on          date not null,
  affected_area_ha     numeric not null,
  loss_percent         numeric not null check (loss_percent between 0 and 100),
  estimated_loss_value numeric,
  status               verification_status not null default 'submitted',
  description          text,
  photo_urls           text[] not null default '{}',
  verifier_note        text,
  verified_by          uuid references public.profiles(id),
  verified_at          timestamptz,
  created_at           timestamptz not null default now()
);
create index if not exists calamity_status_idx   on public.calamity_reports(status);
create index if not exists calamity_farmer_idx   on public.calamity_reports(farmer_id);
create index if not exists calamity_barangay_idx  on public.calamity_reports(barangay);

-- Demand measured from cooperatives ------------------------------------------
-- The Market Saturation Index divides projected supply by demand. That
-- denominator used to be one hardcoded annual constant per crop, which nobody
-- on the ground could verify or correct. Cooperatives buy the produce, so
-- this is where the figure gets its evidence.
create table if not exists public.demand_signals (
  id              uuid primary key default gen_random_uuid(),
  cooperative_id  uuid not null references public.cooperatives(id) on delete cascade,
  crop_id         text not null references public.crops(id),
  period_start    date not null,
  period_end      date not null,
  demand_tons     numeric not null check (demand_tons >= 0),
  buyer_type      buyer_type not null default 'bagsakan',
  price_per_kg    numeric,
  buyer_name      text,
  notes           text,
  created_at      timestamptz not null default now(),
  check (period_end >= period_start)
);
create index if not exists demand_coop_idx   on public.demand_signals(cooperative_id);
create index if not exists demand_crop_idx   on public.demand_signals(crop_id);
create index if not exists demand_period_idx
  on public.demand_signals(period_start, period_end);

-- Technician / BAW coverage ---------------------------------------------------
-- With no approval chain, the technician is an advisory contact rather than a
-- gatekeeper: the farmer needs to know who covers their barangay.
create table if not exists public.barangay_assignments (
  id              uuid primary key default gen_random_uuid(),
  barangay        text not null,
  technician_id   uuid not null references public.profiles(id) on delete cascade,
  role            user_role not null default 'technician',
  technician_name text,
  contact_number  text,
  assigned_at     timestamptz not null default now(),
  unique (barangay, technician_id)
);
create index if not exists assignment_barangay_idx
  on public.barangay_assignments(barangay);

-- Supply chain channels (Objective 3) -----------------------------------------
create table if not exists public.market_channels (
  id              uuid primary key default gen_random_uuid(),
  cooperative_id  uuid not null references public.cooperatives(id) on delete cascade,
  name            text not null,
  type            text not null default 'buy_back',
  capacity_tons   numeric not null,
  crop_ids        text[] not null default '{}',
  price_per_kg    numeric,
  contact         text,
  notes           text,
  created_at      timestamptz not null default now()
);
create index if not exists channels_coop_idx on public.market_channels(cooperative_id);

-- Calibration inputs (Objectives 1 & 2): price history + demand baselines ------
create table if not exists public.market_prices (
  id            uuid primary key default gen_random_uuid(),
  crop_id       text not null references public.crops(id) on delete cascade,
  price_per_kg  numeric not null,
  recorded_on   date not null,
  market        text
);
create index if not exists prices_crop_idx on public.market_prices(crop_id);

create table if not exists public.demand_baselines (
  crop_id             text primary key references public.crops(id) on delete cascade,
  annual_demand_tons  numeric not null,
  updated_at          timestamptz not null default now()
);

-- =============================================================================
-- Triggers
-- =============================================================================
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

drop trigger if exists decl_touch on public.crop_declarations;
create trigger decl_touch before update on public.crop_declarations
  for each row execute function public.touch_updated_at();

-- Issues a farmer registered without an RSBSA number a provisional reference,
-- and clears it when a number is recorded (as in migration 006).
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

drop trigger if exists profiles_provisional_reference on public.profiles;
create trigger profiles_provisional_reference
  before insert or update of rsbsa_number, provisional_reference
  on public.profiles
  for each row execute function public.set_provisional_reference();

-- =============================================================================
-- Row Level Security — DISABLED (custom auth, thesis project)
-- =============================================================================
alter table public.cooperatives        disable row level security;
alter table public.bagsakans           disable row level security;
alter table public.profiles            disable row level security;
alter table public.farms               disable row level security;
alter table public.crops               disable row level security;
alter table public.crop_declarations   disable row level security;
alter table public.declaration_reviews disable row level security;
alter table public.expenses            disable row level security;
alter table public.production_reports  disable row level security;
alter table public.logbook_entries     disable row level security;
alter table public.calamity_reports    disable row level security;
alter table public.market_channels     disable row level security;
alter table public.market_prices       disable row level security;
alter table public.demand_baselines    disable row level security;
alter table public.planned_activities   disable row level security;
alter table public.demand_signals       disable row level security;
alter table public.barangay_assignments disable row level security;

-- =============================================================================
-- Grants — allow the anon (unauthenticated) role full access since RLS is off
-- =============================================================================
grant usage on schema public to anon, authenticated;
grant all privileges on all tables    in schema public to anon, authenticated;
grant all privileges on all sequences in schema public to anon, authenticated;
alter default privileges in schema public
  grant all on tables    to anon, authenticated;
alter default privileges in schema public
  grant all on sequences to anon, authenticated;

-- Except the numbering of provisional references: only the trigger function
-- set_provisional_reference() uses it. Must come after the grants above.
revoke all on sequence public.provisional_reference_seq
  from anon, authenticated, public;

-- =============================================================================
-- Seed reference crops (mirrors lib/core/constants/app_constants.dart).
-- =============================================================================
insert into public.crops
  (id, name, category, suitable_seasons, growth_duration_days,
   baseline_yield_per_ha, unit, baseline_price_per_kg,
   projected_demand_tons, companions, land_suitability)
values
  -- Yields grounded in DA Region VI (Western Visayas) / PSA figures for
  -- smallholder plots: eggplant 8.2 t/ha and tomato 14.4 t/ha are the regional
  -- averages, not the attainable-yield ceilings the app first shipped with.
  ('ampalaya','Ampalaya','Vegetable','{dry,wet}',70,8500,'kg',45,500,'{corn,string_beans}',0.82),
  ('eggplant','Eggplant','Vegetable','{dry,wet}',80,8000,'kg',40,620,'{string_beans,okra}',0.88),
  ('okra','Okra','Vegetable','{dry,wet}',55,8000,'kg',35,410,'{eggplant,ampalaya}',0.84),
  ('string_beans','String Beans','Legume','{dry,wet}',60,7000,'kg',50,360,'{ampalaya,eggplant,corn}',0.86),
  ('tomato','Tomato','Vegetable','{dry}',75,14000,'kg',38,540,'{okra,string_beans}',0.79),
  ('corn','Sweet Corn','Cereal','{wet}',90,4500,'kg',22,700,'{string_beans,ampalaya}',0.81),
  ('squash','Squash','Vegetable','{dry,wet}',85,11000,'kg',25,480,'{corn,okra}',0.83),
  ('pechay','Pechay','Leafy Vegetable','{dry,wet}',35,10000,'kg',30,300,'{okra,eggplant}',0.80)
on conflict (id) do nothing;


-- =============================================================================
-- Planting IDs (PLT-YYYY-NNNNNN) and crop cycle numbers on crop_declarations.
-- Same definitions as supabase/migrations/008_planting_ids_and_cycles.sql,
-- which explains them. Kept at the end so the revokes come after the grants.
-- On a database that already has plantings, existing rows are numbered here.
-- =============================================================================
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

-- 8. Report photos (migration 009) ---------------------------------------------
-- Public-read bucket for the photos attached to calamity reports and farms.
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
  on storage.objects for select using (bucket_id = 'report-photos');
create policy "report photos: anyone can upload"
  on storage.objects for insert with check (bucket_id = 'report-photos');

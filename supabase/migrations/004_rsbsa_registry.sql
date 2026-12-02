-- =============================================================================
-- AgriSense — Migration 004: MAO RSBSA registry lookup
--
-- Lets a farmer who is already enrolled in the RSBSA look up their own record
-- by RSBSA number during registration and pre-fill the form.
--
-- This migration creates the STRUCTURE only. It inserts no farmer records.
-- The registry is filled from the Municipal Agriculture Office's own RSBSA
-- export — see docs/RSBSA_INTEGRATION.md for the import procedure and
-- datasets/rsbsa_registry_template.csv for the column layout.
--
-- Run in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run.
-- =============================================================================

-- 1. Registry table -----------------------------------------------------------
--
-- Holds only what registration needs. Do NOT add birth dates, ID numbers,
-- household, income, or other RSBSA enrollment fields: data minimisation
-- under the Data Privacy Act of 2012 (RA 10173).
create table if not exists public.rsbsa_registry (
  -- As issued, canonical dashed form: RR-PP-MM-BBB-SSSSSS.
  rsbsa_number    text primary key,
  -- Digits only; what lookups and duplicate checks compare on.
  rsbsa_key       text generated always as
                    (regexp_replace(rsbsa_number, '\D', '', 'g')) stored,
  first_name      text not null,
  middle_name     text,
  last_name       text not null,
  name_extension  text,            -- Jr., Sr., III
  contact_number  text,
  barangay        text,            -- barangay of residence
  farm_barangay   text,            -- where the parcel is
  farm_area_ha    numeric check (farm_area_ha is null or farm_area_ha >= 0),
  -- Provenance of each row, so a bad import can be traced and rolled back.
  source_batch    text not null,   -- e.g. 'MAO-RSBSA-2026-11'
  imported_at     timestamptz not null default now(),
  constraint rsbsa_registry_key_len check (length(rsbsa_key) = 15)
);
create unique index if not exists rsbsa_registry_key_uidx
  on public.rsbsa_registry(rsbsa_key);

comment on table public.rsbsa_registry is
  'Read-only copy of the MAO RSBSA enrollment list for the municipality. '
  'Not readable by app clients; accessed only via public.lookup_rsbsa().';

-- 2. Lock the table down ------------------------------------------------------
--
-- Every other AgriSense table runs with RLS disabled and full anon grants
-- (schema.sql). This one must not: the anon key ships inside the app, so a
-- grant here would let anyone download every farmer's details.
--
-- RLS on + no policies + no grants = no direct access for anon/authenticated.
-- schema.sql also sets DEFAULT PRIVILEGES granting new tables to anon, which
-- is why the explicit revoke below is required, not optional.
-- (Not FORCE ROW LEVEL SECURITY: the lookup function below runs as the table
-- owner and must be able to read it.)
alter table public.rsbsa_registry enable row level security;
revoke all on public.rsbsa_registry from anon, authenticated, public;

-- 2b. Lookup throttle ---------------------------------------------------------
--
-- Exact-match-only lookups still allow guessing: Tubungan numbers share the
-- 06-30-79 prefix, so a script could walk the sequence numbers. Each lookup is
-- logged per client IP (as forwarded by the Supabase API gateway) and a client
-- exceeding the limit is refused for the rest of the window.
create table if not exists public.rsbsa_lookup_log (
  id          bigint generated always as identity primary key,
  client_ip   text not null,
  looked_up_at timestamptz not null default now()
);
create index if not exists rsbsa_lookup_log_ip_time_idx
  on public.rsbsa_lookup_log(client_ip, looked_up_at desc);
alter table public.rsbsa_lookup_log enable row level security;
revoke all on public.rsbsa_lookup_log from anon, authenticated, public;

-- 3. The only way in: exact-number lookup ------------------------------------
--
-- * Exact match on all 15 digits; anything else returns no rows. No partial,
--   prefix, wildcard, or name search, so the registry cannot be browsed.
-- * At most one row, with only the fields registration needs.
-- * If an AgriSense account already uses the number, NO personal details are
--   returned — only already_registered = true. Whoever is asking may not be
--   that farmer.
create or replace function public.lookup_rsbsa(p_rsbsa text)
returns table (
  rsbsa_number        text,
  first_name          text,
  middle_name         text,
  last_name           text,
  name_extension      text,
  contact_number      text,
  barangay            text,
  farm_barangay       text,
  farm_area_ha        numeric,
  already_registered  boolean
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_key     text := regexp_replace(coalesce(p_rsbsa, ''), '\D', '', 'g');
  v_headers json;
  v_ip      text;
  v_recent  int;
  -- At most 10 lookups per client per 15 minutes: ample for a farmer
  -- correcting a typo, far too few to walk the number space.
  c_limit   constant int := 10;
  c_window  constant interval := interval '15 minutes';
begin
  begin
    v_headers := current_setting('request.headers', true)::json;
  exception when others then
    v_headers := null;
  end;
  v_ip := coalesce(
    split_part(v_headers ->> 'x-forwarded-for', ',', 1),
    v_headers ->> 'x-real-ip',
    'unknown'
  );

  select count(*) into v_recent
  from public.rsbsa_lookup_log
  where client_ip = v_ip and looked_up_at > now() - c_window;

  if v_recent >= c_limit then
    -- PTxxx codes are returned by PostgREST as HTTP status xxx.
    raise exception 'Too many RSBSA lookups. Try again in a few minutes.'
      using errcode = 'PT429';
  end if;

  insert into public.rsbsa_lookup_log(client_ip) values (v_ip);
  -- Keep the log small; it only needs the current window.
  delete from public.rsbsa_lookup_log where looked_up_at < now() - interval '1 day';

  if length(v_key) <> 15 then
    return;
  end if;

  if exists (
    select 1 from public.profiles p
    where p.rsbsa_number is not null
      and regexp_replace(p.rsbsa_number, '\D', '', 'g') = v_key
  ) then
    return query
      select null::text, null::text, null::text, null::text, null::text,
             null::text, null::text, null::text, null::numeric, true;
    return;
  end if;

  return query
    select r.rsbsa_number, r.first_name, r.middle_name, r.last_name,
           r.name_extension, r.contact_number, r.barangay, r.farm_barangay,
           r.farm_area_ha, false
    from public.rsbsa_registry r
    where r.rsbsa_key = v_key
    limit 1;
end;
$$;

revoke all on function public.lookup_rsbsa(text) from public;
grant execute on function public.lookup_rsbsa(text) to anon, authenticated;

comment on function public.lookup_rsbsa(text) is
  'Registration pre-fill: returns the single RSBSA registry row whose number '
  'exactly matches p_rsbsa, or only already_registered=true if an account '
  'already uses it.';

-- 4. One AgriSense account per RSBSA number ----------------------------------
--
-- Compared on digits only, so '999999001000123' and '99-99-99-001-000123'
-- count as the same number. If existing data already has duplicates, this
-- stops with a list of them instead of failing with a bare index error.
-- Resolve them (with the MAO) and re-run.
do $$
declare
  dupes text;
begin
  select string_agg(k || ' (' || n || ' accounts)', ', ')
    into dupes
  from (
    select regexp_replace(rsbsa_number, '\D', '', 'g') as k, count(*) as n
    from public.profiles
    where rsbsa_number is not null and btrim(rsbsa_number) <> ''
    group by 1
    having count(*) > 1
  ) d;

  if dupes is not null then
    raise exception
      'Cannot enforce one account per RSBSA number: duplicates exist: %', dupes
      using hint = 'Resolve these profiles, then re-run migration 004.';
  end if;
end;
$$;

create unique index if not exists profiles_rsbsa_key_uidx
  on public.profiles ((regexp_replace(rsbsa_number, '\D', '', 'g')))
  where rsbsa_number is not null and btrim(rsbsa_number) <> '';

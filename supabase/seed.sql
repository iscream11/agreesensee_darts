-- =============================================================================
-- AgriSense — database seed (populates all portals)
--
-- Run AFTER schema.sql in the Supabase SQL editor (on an older database, after
-- every script in supabase/migrations up to 006_provisional_reference.sql).
-- Safe to re-run: the seeded demo rows (fixed ids) are reset to the values and
-- dates below; rows the app created are not touched.
--
-- Uses CUSTOM AUTH (no Supabase Auth / auth.users). Login accounts are plain
-- rows in public.profiles with password stored as plain text.
--
-- Login accounts (password: AgriSense123!):
--   mao@agrisense.ph     — MAO administrator  (web portal)
--   baw@agrisense.ph     — Barangay Agri Worker (web)
--   tech@agrisense.ph    — Agri Technician (web)
--   coop@agrisense.ph    — Cooperative (mobile)
--   farmer@agrisense.ph  — Juan Dela Cruz, Farmer (mobile)
--
-- All of it is fictional demo data, shaped like the app's own demo seed
-- (lib/repositories/demo_seed.dart):
--   * Smallholder volumes. Every member has a 0.6-1.8 ha farm with one
--     vegetable plot of 200-1,200 m² on it, and expected yield = plot area x
--     the bundled crop dataset's mean yield per hectare — the figure the app's
--     declaration form uses — so no farmer expects a tonne of one crop in one
--     cycle (the MAO record checks flag 1,000 kg and above).
--   * One oversupply, where it really happens. Ten ampalaya growers deliver to
--     the Tubungan Municipal Bagsakan and harvest within five weeks of each
--     other: 6.48 t against the 4.5 t it takes per 90 days -> High there.
--     Eggplant there is near balance; every other bagsakan and crop has room.
--     Bagsakan demand figures are demo values, not surveyed.
--   * Municipality-wide the association is a small share of demand, so the
--     municipal index reads Low for every crop; harvest-week congestion is
--     counted in farmers, so it still shows.
-- =============================================================================

-- Crop reference for the rows below: the bundled dataset's mean yield (kg/ha),
-- growth period and baseline price (assets/data/crop_agronomics.json and the
-- app's crop catalog) — what the app derives a declaration from. public.crops
-- holds lower "DA Region VI / PSA" yields; the app does not use them for
-- expected yield, so neither does the seed.
create temp table if not exists seed_crop_ref (
  crop_id     text primary key,
  mean_kg_ha  numeric not null,
  growth_days int not null,
  price       numeric not null
);
truncate seed_crop_ref;
insert into seed_crop_ref (crop_id, mean_kg_ha, growth_days, price) values
  ('ampalaya',     12000, 70, 46.61),
  ('eggplant',     18000, 80, 42.19),
  ('okra',          9000, 55, 39.04),
  ('string_beans',  8000, 60, 55.61),
  ('tomato',       20000, 75, 35.99),
  ('corn',          6000, 90, 24.12),
  ('squash',       15000, 85, 26.34),
  ('pechay',       11000, 35, 33.49);

-- 1) Cooperative (must exist before profiles reference it) ---------------------
insert into public.cooperatives
  (id, name, barangay, contact_person, contact_number, member_count, buy_back_capacity_tons, created_at)
values
  ('c0000000-0000-4000-8000-000000000001',
   'Tubungan Vegetable Growers Association', 'Zone I (Poblacion)',
   'Maria Santos', '0917 555 0142', 49, 120, now() - interval '400 days')
on conflict (id) do nothing;

-- 1b) Bagsakan / trading posts (registered by Technicians from farmer interviews)
-- Demand is what each post takes per 90 days (demo values); capacity is its
-- sum. The two local posts are small: Tubungan's 4.5 t of ampalaya is ~170 kg
-- per market day over its two market days a week.
insert into public.bagsakans
  (id, name, barangay, contact_person, contact_number, capacity_tons, crop_demand_tons, created_by, notes, created_at)
values
  ('b0000000-0000-4000-8000-000000000001',
   'Tubungan Municipal Bagsakan', 'Zone I (Poblacion)',
   'Nester T. Tabalina', '0917 555 0210', 24,
   '{"ampalaya": 4.5, "eggplant": 4.8, "okra": 3, "string_beans": 2.5, "tomato": 3.5, "squash": 3, "corn": 1.5, "pechay": 1.2}'::jsonb,
   'a0000000-0000-4000-8000-000000000003',
   'Primary municipal bagsakan operating Tuesday and Friday market days.',
   now() - interval '300 days'),
  ('b0000000-0000-4000-8000-000000000002',
   'Guimbal Coastal Trading Post', 'Zone I (Poblacion)',
   'Ramoncito Garin', '0918 555 0344', 28,
   '{"ampalaya": 5, "eggplant": 6, "okra": 3, "string_beans": 3, "tomato": 4, "squash": 3.5, "corn": 2, "pechay": 1.5}'::jsonb,
   'a0000000-0000-4000-8000-000000000003',
   'Regional consolidator hub serving southern Iloilo coastal towns.',
   now() - interval '250 days'),
  ('b0000000-0000-4000-8000-000000000003',
   'Iloilo Terminal Market (Super) Bagsakan', 'Zone I (Poblacion)',
   'Consolidators Desk', '0919 555 0899', 140,
   '{"ampalaya": 18, "eggplant": 24, "okra": 16, "string_beans": 15, "tomato": 22, "squash": 20, "corn": 15, "pechay": 10}'::jsonb,
   'a0000000-0000-4000-8000-000000000003',
   'Main provincial wholesale terminal where upland vegetable bulk deliveries land.',
   now() - interval '240 days')
on conflict (id) do update
  set name             = excluded.name,
      capacity_tons    = excluded.capacity_tons,
      crop_demand_tons = excluded.crop_demand_tons;

-- 2) Named login accounts (plain text password) --------------------------------
insert into public.profiles
  (id, email, password, first_name, middle_name, last_name, username, role,
   barangay, cooperative_id, contact_number, rsbsa_number, verification,
   verified_at, created_at)
values
  ('a0000000-0000-4000-8000-000000000001',
   'mao@agrisense.ph', 'AgriSense123!', 'Roberto', null, 'Aquino',
   'roberto.aquino', 'mao', 'Zone I (Poblacion)', null,
   '0917 555 0001', null, 'verified',
   now() - interval '400 days', now() - interval '400 days'),

  ('a0000000-0000-4000-8000-000000000002',
   'baw@agrisense.ph', 'AgriSense123!', 'Lourdes', null, 'Gabon',
   'lourdes.gabon', 'baw', 'Igpaho', null,
   '0918 555 0002', null, 'verified',
   now() - interval '400 days', now() - interval '400 days'),

  ('a0000000-0000-4000-8000-000000000003',
   'tech@agrisense.ph', 'AgriSense123!', 'Felix', null, 'Donado',
   'felix.donado', 'technician', 'Zone I (Poblacion)', null,
   '0917 555 0003', null, 'verified',
   now() - interval '400 days', now() - interval '400 days'),

  ('a0000000-0000-4000-8000-000000000004',
   'coop@agrisense.ph', 'AgriSense123!', 'Maria', 'Luisa', 'Santos',
   'maria.santos', 'cooperative', 'Zone I (Poblacion)',
   'c0000000-0000-4000-8000-000000000001',
   '0917 555 0142', null, 'verified',
   now() - interval '400 days', now() - interval '400 days'),

  ('a0000000-0000-4000-8000-000000000005',
   'farmer@agrisense.ph', 'AgriSense123!', 'Juan', 'Ramos', 'Dela Cruz',
   'juan.delacruz', 'farmer', 'Igpaho',
   'c0000000-0000-4000-8000-000000000001',
   '0918 555 0005', '99-99-99-002-000123', 'verified',
   now() - interval '118 days', now() - interval '120 days')
on conflict (id) do update
  set first_name     = excluded.first_name,
      last_name      = excluded.last_name,
      username       = excluded.username,
      role           = excluded.role,
      cooperative_id = excluded.cooperative_id,
      rsbsa_number   = excluded.rsbsa_number,
      verification   = excluded.verification,
      password       = excluded.password;

-- Juan's RSBSA number (synthetic range, 99-99-99-…) was verified by the seeded
-- technician account, so the record says who decided it.
update public.profiles
   set verified_by = 'a0000000-0000-4000-8000-000000000003'
 where id = 'a0000000-0000-4000-8000-000000000005'
   and verification = 'verified'
   and verified_by is null;

-- Juan delivers to the Tubungan Municipal Bagsakan, as recorded at his
-- technician interview.
update public.profiles
   set default_bagsakan_id = 'b0000000-0000-4000-8000-000000000001'
 where id = 'a0000000-0000-4000-8000-000000000005';

-- 3) Juan's farm (Phase 1) -----------------------------------------------------
insert into public.farms
  (id, owner_id, name, barangay, total_area_ha, latitude, longitude, soil_type,
   previous_crops, previous_activities, created_at)
values
  ('a2000000-0000-4000-8000-000000000005',
   'a0000000-0000-4000-8000-000000000005',
   'Dela Cruz Family Farm', 'Igpaho', 1.5, 10.7896, 122.3186, 'Clay loam',
   '{ampalaya,eggplant}',
   'Rice paddy (wet season), vegetables (dry season).',
   now() - interval '120 days')
on conflict (id) do nothing;

-- 4) Juan's declarations (two standing + one harvested last season) -------------
-- 700 m² of ampalaya and 400 m² of eggplant on his 1.5 ha farm (rice in the
-- wet season, vegetables in the dry), and last season's 800 m² of okra.
-- Expected yield = area x the dataset mean: 840, 720 and 720 kg.
insert into public.crop_declarations
  (id, farmer_id, farm_id, crop_id, variety, area_ha, seedling_sowing_date,
   planting_date, expected_harvest_date, expected_yield_kg, barangay, status,
   companion_crop_ids, projected_price_per_kg, risk_at_declaration,
   bagsakan_id, notes, created_at, updated_at)
values
  ('a3000000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000005', 'a2000000-0000-4000-8000-000000000005',
   'ampalaya', 'Galaxy', 0.07, null, current_date - 40, current_date + 30,
   round(0.07 * 12000), 'Igpaho', 'active', '{}', 45, 'caution',
   'b0000000-0000-4000-8000-000000000001',
   'First declaration of the dry season.',
   now() - interval '45 days', now()),

  ('a3000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000005', 'a2000000-0000-4000-8000-000000000005',
   'eggplant', 'Casino', 0.04, current_date - 38, current_date - 10,
   current_date + 70, round(0.04 * 18000), 'Igpaho', 'active',
   '{string_beans}', 40, 'low',
   'b0000000-0000-4000-8000-000000000001', null,
   now() - interval '10 days', now()),

  ('a3000000-0000-4000-8000-000000000003',
   'a0000000-0000-4000-8000-000000000005', 'a2000000-0000-4000-8000-000000000005',
   'okra', 'Smooth Green', 0.08, null, current_date - 145, current_date - 90,
   round(0.08 * 9000), 'Igpaho', 'harvested', '{}', 35, null,
   'b0000000-0000-4000-8000-000000000001', 'Last season project.',
   now() - interval '150 days', now())
on conflict (id) do update
  set area_ha               = excluded.area_ha,
      seedling_sowing_date  = excluded.seedling_sowing_date,
      planting_date         = excluded.planting_date,
      expected_harvest_date = excluded.expected_harvest_date,
      expected_yield_kg     = excluded.expected_yield_kg,
      status                = excluded.status,
      bagsakan_id           = excluded.bagsakan_id,
      updated_at            = excluded.updated_at;

-- 5) Juan's expense ledger (Objective 2) --------------------------------------
-- Sized to the plots. Ampalaya: ₱2,660 forty days into a 70-day crop, against
-- the dataset's ~₱8,200 full-season cost for 0.07 ha. Okra: the dataset's
-- per-hectare seed, fertilizer and labor costs x 0.08 ha.
insert into public.expenses
  (id, declaration_id, farmer_id, category, description, amount, incurred_on)
values
  ('e0000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','seed','Galaxy F1 ampalaya seeds (25 g pack)',380,current_date - 44),
  ('e0000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','fertilizer','Basal fertilizer application',520,current_date - 38),
  ('e0000000-0000-4000-8000-000000000003','a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','labor','Land prep & trellising (2 man-days)',900,current_date - 38),
  ('e0000000-0000-4000-8000-000000000004','a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','irrigation','Pump fuel',300,current_date - 20),
  ('e0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','pesticide','Foliar spray vs. fruit fly',560,current_date - 12),
  ('e0000000-0000-4000-8000-000000000006','a3000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000005','seed','Okra seeds',200,current_date - 145),
  ('e0000000-0000-4000-8000-000000000007','a3000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000005','fertilizer','Urea + complete',1280,current_date - 135),
  ('e0000000-0000-4000-8000-000000000008','a3000000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000005','labor','Weeding & harvest labor',2400,current_date - 95)
on conflict (id) do update
  set description = excluded.description,
      amount      = excluded.amount,
      incurred_on = excluded.incurred_on;

-- 6) Post-harvest production report for the okra project (realized P&L) ---------
-- 690 kg from the 720 kg the plot was expected to give, sold at the bagsakan
-- Juan delivers to.
insert into public.production_reports
  (id, declaration_id, farmer_id, actual_yield_kg, actual_price_per_kg,
   harvested_on, loss_kg, sold_to_channel, buyer_name, bagsakan_id, notes,
   created_at)
values
  ('a4000000-0000-4000-8000-000000000003',
   'a3000000-0000-4000-8000-000000000003',
   'a0000000-0000-4000-8000-000000000005',
   690, 36.75, current_date - 90, 30,
   'bagsakan', 'Tubungan Municipal Bagsakan',
   'b0000000-0000-4000-8000-000000000001',
   'Good season; minor rejects from fruit borer.',
   (current_date - 90)::timestamptz)
on conflict (id) do update
  set actual_yield_kg     = excluded.actual_yield_kg,
      actual_price_per_kg = excluded.actual_price_per_kg,
      harvested_on        = excluded.harvested_on,
      loss_kg             = excluded.loss_kg,
      sold_to_channel     = excluded.sold_to_channel,
      buyer_name          = excluded.buyer_name,
      bagsakan_id         = excluded.bagsakan_id;

-- 7) Juan's agronomic logbook (Objective 4) -----------------------------------
insert into public.logbook_entries
  (id, farmer_id, declaration_id, activity, title, performed_on, details, input_used, quantity, unit, cost)
values
  ('109b0000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','land_prep','Plowing and bed preparation',current_date - 44,'Two passes, raised beds at 1m spacing.',null,null,null,null),
  ('109b0000-0000-4000-8000-000000000002','a0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','planting','Direct seeding of ampalaya',current_date - 40,null,'Galaxy F1',25,'g',null),
  ('109b0000-0000-4000-8000-000000000003','a0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','fertilizing','Basal fertilizer application',current_date - 38,null,'Complete 14-14-14',15,'kg',520),
  ('109b0000-0000-4000-8000-000000000004','a0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','pest_control','Foliar spray vs. fruit fly',current_date - 12,null,'Cypermethrin',0.25,'L',560),
  ('109b0000-0000-4000-8000-000000000005','a0000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001','weeding','First weeding / off-barring',current_date - 26,null,null,null,null,null)
on conflict (id) do update
  set performed_on = excluded.performed_on,
      quantity     = excluded.quantity,
      unit         = excluded.unit,
      cost         = excluded.cost;

-- 7b) Pair the two costs that belong to a logged activity ----------------------
-- The ₱520 fertilizer and the ₱560 spray appear in both the ledger and the
-- logbook because they are the *same* cost. Left unlinked they read as four
-- separate outlays; linked, the app shows two, entered once. (The link is set
-- here rather than inline because expenses are inserted before logbook_entries.)
update public.expenses e
   set logbook_entry_id = v.log_id,
       description      = v.description,
       incurred_on      = v.incurred_on
  from (values
    ('e0000000-0000-4000-8000-000000000002'::uuid,
     '109b0000-0000-4000-8000-000000000003'::uuid,
     'Basal fertilizer application', current_date - 38),
    ('e0000000-0000-4000-8000-000000000005'::uuid,
     '109b0000-0000-4000-8000-000000000004'::uuid,
     'Foliar spray vs. fruit fly', current_date - 12)
  ) as v(expense_id, log_id, description, incurred_on)
 where e.id = v.expense_id;

update public.logbook_entries l
   set expense_id = v.expense_id
  from (values
    ('109b0000-0000-4000-8000-000000000003'::uuid,
     'e0000000-0000-4000-8000-000000000002'::uuid),
    ('109b0000-0000-4000-8000-000000000004'::uuid,
     'e0000000-0000-4000-8000-000000000005'::uuid)
  ) as v(log_id, expense_id)
 where l.id = v.log_id;

-- 8) Juan's calamity report (Objective 4) — under MAO review -------------------
insert into public.calamity_reports
  (id, farmer_id, declaration_id, crop_id, barangay, type, occurred_on,
   affected_area_ha, loss_percent, estimated_loss_value, status, description)
values
  -- 300 m² of the 700 m² plot; 35% of its expected 360 kg at ₱45/kg.
  ('ca100000-0000-4000-8000-000000000001',
   'a0000000-0000-4000-8000-000000000005',
   'a3000000-0000-4000-8000-000000000001',
   'ampalaya', 'Igpaho', 'typhoon', current_date - 8,
   0.03, 35, 5670, 'under_review',
   'Strong winds from TS "Crising" lodged trellises on the lower plot.')
on conflict (id) do update
  set occurred_on          = excluded.occurred_on,
      affected_area_ha     = excluded.affected_area_ha,
      loss_percent         = excluded.loss_percent,
      estimated_loss_value = excluded.estimated_loss_value;

-- 9) (retired) Validation audit trail ------------------------------------------
-- The BAW -> Technician -> MAO validation chain was retired, so no review
-- rows are seeded. public.declaration_reviews is kept only for history.

-- 10) Cooperative buy-back / alternative market channels (Objective 3) ----------
insert into public.market_channels
  (id, cooperative_id, name, type, capacity_tons, crop_ids, price_per_kg, contact, notes)
values
  ('c4a00000-0000-4000-8000-000000000001','c0000000-0000-4000-8000-000000000001','Association Surplus Buy-back','buy_back',60,'{ampalaya,eggplant,okra}',38,'0917 555 0142','Guaranteed floor price for member surplus.'),
  ('c4a00000-0000-4000-8000-000000000002','c0000000-0000-4000-8000-000000000001','Iloilo City Terminal Market','neighboring_market',200,'{ampalaya,tomato,squash}',42,'La Paz Public Market consolidators',null),
  ('c4a00000-0000-4000-8000-000000000003','c0000000-0000-4000-8000-000000000001','AgriProcess Pickling Plant','processor',80,'{ampalaya,squash}',30,'procurement@agriprocess.ph','Absorbs Grade-B produce for pickling.')
on conflict (id) do nothing;

-- 11) 48 association members + farms + declarations (municipal realism) ---------
-- Each member has a 0.6-1.8 ha farm and one vegetable plot of 200-1,200 m² on
-- it; expected yield = plot area x the dataset mean (seed_crop_ref), so every
-- planting is 300-900 kg. Ampalaya is the cash crop and is over-planted: 18
-- growers whose harvests cluster into a five-week band, the coordination
-- failure AgriSense exists to surface. Each member delivers to the bagsakan
-- recorded at their interview — Tubungan, Tubungan, Guimbal, Super in turn —
-- and their declaration names it, so every planting is counted at a bagsakan.
-- The technician encoded the first six members' declarations.
do $$
declare
  coop   uuid := 'c0000000-0000-4000-8000-000000000001';
  tech   uuid := 'a0000000-0000-4000-8000-000000000003';
  -- Indexed by 1 + (i % 4).
  hubs   uuid[] := array['b0000000-0000-4000-8000-000000000001',
                         'b0000000-0000-4000-8000-000000000001',
                         'b0000000-0000-4000-8000-000000000002',
                         'b0000000-0000-4000-8000-000000000003']::uuid[];
  fnames text[] := array['Jose','Maria','Antonio','Rosa','Pedro','Ana','Mario','Linda','Carlos','Elena','Ramon','Teresa','Andres','Carmen','Felipe','Lucia'];
  lnames text[] := array['Reyes','Santos','Cruz','Bautista','Garcia','Ramos','Mendoza','Flores','Villanueva','Castro','Aquino','Gabon','Donado','Salcedo'];
  brgys  text[] := array['Igpaho','Badiang','Bagunanay','Bondoc','Buenavista','Cadabdab','Igdampog Sur','Igtuble','Molina','Morcillas','Zone I (Poblacion)','Tabat','Talento','Teniente Benito'];
  i      int;
  n      int;
  uid    uuid;
  fid    uuid;
  hub    uuid;
  cropid text;
  plots  numeric[];
  ar     numeric;
  hv     date;
  brgy   text;
  growth int;
  mean_kg numeric;
  bprice numeric;
begin
  for i in 1..48 loop
    uid   := ('b1000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid;
    fid   := ('b2000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid;
    brgy  := brgys[1 + (i % array_length(brgys,1))];
    hub   := hubs[1 + (i % 4)];

    -- Verification follows the evidence, as in the app's demo seed: most
    -- members were verified by the seeded technician against their RSBSA
    -- number; every 8th gave a number nobody has checked yet (pending); every
    -- 12th (i % 12 = 5) gave none (unverified). RSBSA numbers are in the
    -- synthetic test range 99-99-99-… (no such PSGC region), never real ones.
    --
    -- Members without a number get a provisional reference (PROV-000001 …) from
    -- the same trigger and sequence as any farmer who registers without one, so
    -- none is written here and none can clash with an account already there.
    -- Re-running keeps the reference a member has, and issues one to a member
    -- seeded before migration 006.
    insert into public.profiles
      (id, email, password, first_name, last_name, username, role,
       barangay, cooperative_id, rsbsa_number, verification, verified_by,
       verified_at, default_bagsakan_id, created_at)
    values
      (uid, 'bg'||i||'@agrisense.local', 'AgriSense123!',
       fnames[1 + (i % array_length(fnames,1))],
       lnames[1 + (i % array_length(lnames,1))],
       'farmer'||i,
       'farmer', brgy, coop,
       case when i % 12 = 5 then null
            else '99-99-99-002-' || lpad((200000 + i)::text, 6, '0') end,
       (case when i % 12 = 5 then 'unverified'
             when i % 8 = 0  then 'pending'
             else 'verified' end)::account_verification,
       case when i % 12 = 5 or i % 8 = 0 then null
            else tech end,
       case when i % 12 = 5 or i % 8 = 0 then null
            else now() - interval '90 days' end,
       hub,
       now())
    on conflict (id) do update
      set default_bagsakan_id   = excluded.default_bagsakan_id,
          provisional_reference = coalesce(
            public.profiles.provisional_reference,
            excluded.provisional_reference);

    -- The whole farm (rice and other uses included); the vegetable plot is a
    -- small part of it.
    insert into public.farms
      (id, owner_id, barangay, total_area_ha, soil_type, created_at)
    values
      (fid, uid, brgy, round((0.6 + (i % 9) * 0.15)::numeric, 2),
       (array['Clay loam','Loam','Sandy loam'])[1 + (i % 3)], now())
    on conflict (id) do nothing;

    -- Crop mix as smallholders in an upland vegetable association plant it;
    -- plot sizes (ha) are cycled across each crop's growers and keep every
    -- planting under a tonne: 0.07 ha of ampalaya is 840 kg, 0.05 ha of
    -- eggplant 900 kg, 0.12 ha of sweet corn 720 kg. Harvest dates are
    -- spread, but the ampalaya growers cluster into a five-week band — a real
    -- glut, not every farmer picking on the same day.
    if i <= 18 then
      cropid := 'ampalaya';     n := i - 1;
      plots  := array[0.05, 0.07, 0.04, 0.06, 0.03, 0.07, 0.05];
      hv     := current_date + 20 + (i % 35);
    elsif i <= 31 then
      cropid := 'eggplant';     n := i - 19;
      plots  := array[0.03, 0.05, 0.02, 0.04, 0.03];
      hv     := current_date + 25 + (i % 55);
    elsif i <= 36 then
      cropid := 'okra';         n := i - 32;
      plots  := array[0.06, 0.09, 0.05, 0.08, 0.07];
      hv     := current_date + 30 + (i % 70);
    elsif i <= 40 then
      cropid := 'string_beans'; n := i - 37;
      plots  := array[0.08, 0.10, 0.06, 0.09];
      hv     := current_date + 35 + (i % 75);
    elsif i <= 43 then
      cropid := 'tomato';       n := i - 41;
      plots  := array[0.03, 0.04, 0.02];
      hv     := current_date + 40 + (i % 80);
    elsif i <= 46 then
      cropid := 'squash';       n := i - 44;
      plots  := array[0.04, 0.05, 0.06];
      hv     := current_date + 45 + (i % 85);
    elsif i = 47 then
      cropid := 'corn';         n := 0;
      plots  := array[0.12];
      hv     := current_date + 60;
    else
      cropid := 'pechay';       n := 0;
      plots  := array[0.06];
      hv     := current_date + 22;
    end if;
    ar := plots[1 + (n % array_length(plots, 1))];

    select r.growth_days, r.mean_kg_ha, r.price
      into growth, mean_kg, bprice
      from seed_crop_ref r where r.crop_id = cropid;

    -- Declarations are records, not applications: every standing crop is
    -- simply active.
    insert into public.crop_declarations
      (id, farmer_id, farm_id, crop_id, variety, area_ha, planting_date,
       expected_harvest_date, expected_yield_kg, barangay, status,
       projected_price_per_kg, bagsakan_id, recorded_by, created_at,
       updated_at)
    values
      (('b3000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid,
       uid, fid, cropid,
       initcap(replace(cropid,'_',' ')) || ' local', ar,
       hv - growth, hv, round(ar * mean_kg), brgy, 'active', bprice,
       hub, case when i <= 6 then tech end,
       now() - interval '40 days', now())
    on conflict (id) do update
      set crop_id                = excluded.crop_id,
          area_ha                = excluded.area_ha,
          planting_date          = excluded.planting_date,
          expected_harvest_date  = excluded.expected_harvest_date,
          expected_yield_kg      = excluded.expected_yield_kg,
          status                 = excluded.status,
          projected_price_per_kg = excluded.projected_price_per_kg,
          bagsakan_id            = excluded.bagsakan_id,
          recorded_by            = excluded.recorded_by,
          updated_at             = excluded.updated_at;
  end loop;
end $$;

-- 12) Demand baselines (saturation denominator; web reference data) -------------
insert into public.demand_baselines (crop_id, annual_demand_tons) values
  ('ampalaya',500),('eggplant',620),('okra',410),('string_beans',360),
  ('tomato',540),('corn',700),('squash',480),('pechay',300)
on conflict (crop_id) do update set annual_demand_tons = excluded.annual_demand_tons;

-- 13) 36-month farmgate price history (calibration; Objectives 1 & 2) -----------
delete from public.market_prices where market = 'Tubungan farmgate';
insert into public.market_prices (crop_id, price_per_kg, recorded_on, market)
select c.crop_id,
       round((c.base * (1 + 0.04 * (yr - 2023)) *
              (1 + c.amp * ((array[1.00,0.90,0.85,0.88,0.98,1.05,1.15,1.20,1.18,1.10,1.02,1.05])[mo] - 1))
             )::numeric, 2),
       make_date(yr, mo, 1),
       'Tubungan farmgate'
from (values
  ('ampalaya', 42::numeric, 1.0::numeric),
  ('eggplant', 38, 0.9),
  ('okra', 35, 0.9),
  ('string_beans', 50, 1.0),
  ('tomato', 32, 1.5),
  ('corn', 22, 0.6),
  ('squash', 24, 0.7),
  ('pechay', 30, 1.2)
) as c(crop_id, base, amp)
cross join generate_series(2023, 2025) as yr
cross join generate_series(1, 12) as mo;

-- 14) Keep cooperative member_count in sync with seeded members ----------------
update public.cooperatives c
set member_count = (
  select count(*) from public.profiles p
  where p.cooperative_id = c.id and p.role = 'farmer'
)
where c.id = 'c0000000-0000-4000-8000-000000000001';


-- 15) Cooperative demand commitments (saturation denominator) -------------------
-- Demand declared by a cooperative takes precedence over the municipal monthly
-- baseline, so the oversupply warnings farmers see rest on a figure someone is
-- accountable for rather than a hardcoded constant.
insert into public.demand_signals
  (id, cooperative_id, crop_id, period_start, period_end, demand_tons,
   buyer_type, price_per_kg, buyer_name, notes, created_at)
values
  ('d1000000-0000-4000-8000-000000000001',
   'c0000000-0000-4000-8000-000000000001', 'ampalaya',
   current_date - 15, current_date + 45, 34, 'bagsakan', 40,
   'Tubungan Bagsakan', 'Weekly consolidation every Tuesday and Friday.', now()),
  ('d1000000-0000-4000-8000-000000000002',
   'c0000000-0000-4000-8000-000000000001', 'eggplant',
   current_date - 10, current_date + 50, 52, 'institutional', 44,
   'DepEd school feeding programme', null, now()),
  ('d1000000-0000-4000-8000-000000000003',
   'c0000000-0000-4000-8000-000000000001', 'pechay',
   current_date - 5, current_date + 25, 18, 'retail', 35,
   'Iloilo City retailers', null, now())
on conflict (id) do nothing;

-- 16) Barangay technician coverage ---------------------------------------------
-- With no approval chain, the technician is an advisory contact rather than a
-- gatekeeper; the farmer dashboard shows who covers their barangay.
insert into public.barangay_assignments
  (id, barangay, technician_id, role, technician_name, contact_number, assigned_at)
values
  ('d2000000-0000-4000-8000-000000000001', 'Igpaho',
   'a0000000-0000-4000-8000-000000000003', 'technician',
   'Engr. Felix Donado', '0917 555 0003', now() - interval '200 days'),
  ('d2000000-0000-4000-8000-000000000002', 'Zone I (Poblacion)',
   'a0000000-0000-4000-8000-000000000003', 'technician',
   'Engr. Felix Donado', '0917 555 0003', now() - interval '200 days'),
  ('d2000000-0000-4000-8000-000000000003', 'Igpaho',
   'a0000000-0000-4000-8000-000000000002', 'baw',
   'Lourdes Gabon', '0918 555 0002', now() - interval '200 days')
on conflict (barangay, technician_id) do nothing;

-- 17) Crop calendar for Juan's standing ampalaya --------------------------------
-- The crop's agronomic protocol expanded against its real planting date. The
-- app regenerates this whenever a declaration is saved; seeding a slice of it
-- means the calendar and the "needs doing now" card are populated on first run.
insert into public.planned_activities
  (id, declaration_id, farmer_id, activity, title, scheduled_on,
   days_after_planting, suggested_input, suggested_qty_per_ha, unit, status,
   completed_on, created_at)
select
  ('d3000000-0000-4000-8000-' || lpad(v.n::text, 12, '0'))::uuid,
  'a3000000-0000-4000-8000-000000000001',
  'a0000000-0000-4000-8000-000000000005',
  v.activity::activity_type, v.title,
  current_date + v.offset_days, v.dap, v.input, v.qty, v.unit,
  v.status::planned_activity_status,
  case when v.status = 'done' then current_date + v.offset_days end,
  now()
from (values
  (1, 'land_prep',   'Plow and first harrow',        -54, -14, null,  null, null, 'done'),
  (2, 'fertilizing', 'Apply basal fertilizer',       -40,   0,
      'Complete 14-14-14 + compost', 4.0, 'bags', 'done'),
  (3, 'weeding',     'First weeding / off-barring',  -26,  14, null,  null, null, 'done'),
  (4, 'pest_control','Scheduled protective spray',    -3,  37,
      'Cypermethrin / fungicide rotation', 0.5, 'L', 'pending'),
  (5, 'irrigation',  'Irrigate',                       1,  41, null,  null, null, 'pending'),
  (6, 'fertilizing', 'Flowering-stage fertilizer',     4,  44,
      'Urea 46-0-0', 1.0, 'bags', 'pending'),
  -- Planted 40 days ago + 70 days = the declaration's harvest date.
  (7, 'harvesting',  'Harvest - pick 1',              30,  70, null,  null, null, 'pending')
) as v(n, activity, title, offset_days, dap, input, qty, unit, status)
on conflict (id) do update
  set scheduled_on        = excluded.scheduled_on,
      days_after_planting = excluded.days_after_planting;

-- 17b) The three operations already done, each with its logbook entry ----------
-- As the app writes them: linked both ways, and done on the date in the logbook.
update public.planned_activities p
   set logbook_entry_id = l.id,
       completed_on     = l.performed_on
  from (values
    ('d3000000-0000-4000-8000-000000000001'::uuid,
     '109b0000-0000-4000-8000-000000000001'::uuid),
    ('d3000000-0000-4000-8000-000000000002'::uuid,
     '109b0000-0000-4000-8000-000000000003'::uuid),
    ('d3000000-0000-4000-8000-000000000003'::uuid,
     '109b0000-0000-4000-8000-000000000005'::uuid)
  ) as v(planned_id, log_id)
  join public.logbook_entries l on l.id = v.log_id
 where p.id = v.planned_id
   and p.status = 'done'
   and (p.logbook_entry_id is null or p.logbook_entry_id = l.id);

update public.logbook_entries l
   set planned_activity_id = p.id
  from public.planned_activities p
 where p.logbook_entry_id = l.id
   and p.id in ('d3000000-0000-4000-8000-000000000001',
                'd3000000-0000-4000-8000-000000000002',
                'd3000000-0000-4000-8000-000000000003');


-- 18) Completed previous season — the supply chain ------------------------------
-- The current declarations are all still standing, so nothing had been sold and
-- the MAO's supply-chain dashboard had a single record to draw. This backfills
-- a finished cycle for members 1-34: the same crop on the same plot, harvested
-- 8-22 days before the current planting went in (so every harvest falls in the
-- 90 days the bagsakan cards compare deliveries over), at 85-105% of what the
-- plot was expected to give — every one under a tonne. The technician recorded
-- them in post-harvest interviews.
--
-- The distribution is the point. Roughly 40% reaches a bagsakan (the channel
-- the municipality can see) — the one the member delivers to, named by id and
-- by its registered name, so the record and the interview agree — while
-- traders buying at the farmgate and buyers from neighbouring towns take about
-- 30% straight out of the monitored chain. That gap is the "diin nagkadto ang
-- supply?" the dashboard exists to answer — and the prices show why it
-- happens: a viajero pays ~18% below the bagsakan but collects at the farm,
-- while hauling to the city market earns ~18% more.
do $$
declare
  tech      uuid := 'a0000000-0000-4000-8000-000000000003';
  i         int;
  uid       uuid;
  did       uuid;
  cur       record;
  growth    int;
  mean_kg   numeric;
  bprice    numeric;
  hv        date;
  expected  numeric;
  yieldkg   numeric;
  loss      numeric;
  chan      text;
  buyer     text;
  hub       uuid;
  price     numeric;
  slot      int;
  -- 20-slot cycle: 8 bagsakan, 4 trader, 3 cooperative, 2 direct market,
  -- 2 neighbouring municipality, 1 own consumption.
  channels  text[] := array[
    'bagsakan','trader','bagsakan','cooperative','bagsakan','direct_market',
    'bagsakan','trader','cooperative','bagsakan','neighbouring_municipality',
    'bagsakan','trader','cooperative','bagsakan','direct_market','trader',
    'bagsakan','neighbouring_municipality','own_consumption'];
  traders   text[] := array['Viajero — Guimbal','Viajero — Tigbauan',
                            'Farmgate consolidator (Oton)'];
  outsiders text[] := array['Miagao consolidator','Igbaras buyer',
                            'San Joaquin trader'];
begin
  for i in 1..34 loop
    uid := ('b1000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid;
    did := ('b4000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid;

    -- The member's current planting: the same plot and crop, one cycle on.
    select d.crop_id, d.area_ha, d.planting_date, d.barangay, d.farm_id,
           d.bagsakan_id
      into cur
      from public.crop_declarations d
     where d.id = ('b3000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid;
    if not found then continue; end if;   -- member not seeded; skip

    select r.growth_days, r.mean_kg_ha, r.price
      into growth, mean_kg, bprice
      from seed_crop_ref r where r.crop_id = cur.crop_id;

    hv       := least(cur.planting_date, current_date) - (8 + (i % 8) * 2);
    expected := round(cur.area_ha * mean_kg);
    -- Real harvests land under the agronomic mean more often than over it.
    yieldkg  := round(expected * (0.85 + (i % 5) * 0.05));
    loss     := round(yieldkg * (0.01 + (i % 4) * 0.01));

    slot  := 1 + (i % array_length(channels,1));
    chan  := channels[slot];
    hub   := null;

    -- Price follows the channel, which is what makes the routing a real choice
    -- rather than an arbitrary label.
    if chan = 'bagsakan' then
      price := round(bprice, 2);
      hub   := cur.bagsakan_id;
      select b.name into buyer from public.bagsakans b where b.id = hub;
    elsif chan = 'cooperative' then
      price := round(bprice * 1.05, 2);
      buyer := 'TVGA Buy-back Program';
    elsif chan = 'trader' then
      price := round(bprice * 0.82, 2);
      buyer := traders[1 + (i % array_length(traders,1))];
    elsif chan = 'direct_market' then
      price := round(bprice * 1.18, 2);
      buyer := 'La Paz Terminal Market';
    elsif chan = 'neighbouring_municipality' then
      price := round(bprice * 1.10, 2);
      buyer := outsiders[1 + (i % array_length(outsiders,1))];
    else
      price := round(bprice, 2);   -- imputed value; not actually sold
      buyer := null;
    end if;

    insert into public.crop_declarations
      (id, farmer_id, farm_id, crop_id, variety, area_ha, planting_date,
       expected_harvest_date, expected_yield_kg, barangay, status,
       projected_price_per_kg, bagsakan_id, recorded_by, notes, created_at,
       updated_at)
    values
      (did, uid, cur.farm_id, cur.crop_id,
       initcap(replace(cur.crop_id,'_',' ')) || ' local', cur.area_ha,
       hv - growth, hv, expected, cur.barangay, 'harvested',
       bprice, cur.bagsakan_id, tech,
       'Previous cycle, recorded at the post-harvest interview.',
       (hv - growth)::timestamptz, hv::timestamptz)
    on conflict (id) do update
      set crop_id                = excluded.crop_id,
          area_ha                = excluded.area_ha,
          planting_date          = excluded.planting_date,
          expected_harvest_date  = excluded.expected_harvest_date,
          expected_yield_kg      = excluded.expected_yield_kg,
          barangay               = excluded.barangay,
          status                 = excluded.status,
          projected_price_per_kg = excluded.projected_price_per_kg,
          bagsakan_id            = excluded.bagsakan_id,
          recorded_by            = excluded.recorded_by,
          notes                  = excluded.notes,
          updated_at             = excluded.updated_at;

    -- Only a bagsakan delivery names a bagsakan (see migration 005).
    insert into public.production_reports
      (id, declaration_id, farmer_id, actual_yield_kg, actual_price_per_kg,
       harvested_on, loss_kg, sold_to_channel, buyer_name, bagsakan_id,
       recorded_by, created_at)
    values
      (('b5000000-0000-4000-8000-' || lpad(i::text,12,'0'))::uuid,
       did, uid, yieldkg, price, hv, loss,
       chan::sales_channel, buyer, hub, tech, hv::timestamptz)
    on conflict (id) do update
      set actual_yield_kg     = excluded.actual_yield_kg,
          actual_price_per_kg = excluded.actual_price_per_kg,
          harvested_on        = excluded.harvested_on,
          loss_kg             = excluded.loss_kg,
          sold_to_channel     = excluded.sold_to_channel,
          buyer_name          = excluded.buyer_name,
          bagsakan_id         = excluded.bagsakan_id,
          recorded_by         = excluded.recorded_by,
          created_at          = excluded.created_at;
  end loop;
end $$;

drop table if exists seed_crop_ref;

-- =============================================================================
-- Done. Sign in with:
--   farmer@agrisense.ph / AgriSense123!   (Farmer mobile portal)
--   coop@agrisense.ph   / AgriSense123!   (Cooperative mobile portal)
--   mao@agrisense.ph    / AgriSense123!   (MAO web portal)
-- =============================================================================

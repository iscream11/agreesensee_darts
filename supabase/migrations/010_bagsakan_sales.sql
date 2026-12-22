-- =============================================================================
-- AgriSense — Migration 010: bagsakan sales and available yield
--
-- A farmer can sell one harvest in parts at several bagsakans. Each part is a
-- row in `bagsakan_sales`, and what the farmer still has is derived, never
-- stored:
--
--     available = harvested yield − loss (production_reports) − sold (bagsakan_sales)
--
-- so every bagsakan's form reads the same figure and no counter can drift.
--
--   1. Table `bagsakan_sales` — one row per crop per harvest lot sold. A sale
--      of 20 kg eggplant that spans two harvests is two rows sharing one
--      sale_group_id; the oldest harvest is used first.
--   2. Views `farmer_yield_lots` (per harvest) and `farmer_available_yield`
--      (per farmer and crop) for the app and the MAO web portal.
--   3. Function `record_bagsakan_sales` — checks the quantities, deducts and
--      records in one transaction. It locks the farmer's profile row first, so
--      two submissions for the same farmer run one after the other and cannot
--      sell the same kilograms twice. A sale_group_id the client generates
--      makes a retried submission return the first one instead of selling
--      again.
--   4. Trigger on `production_reports` — a harvest cannot be edited down below
--      what has already been sold from it.
--
-- The table is read-only to the app: rows go in only through the function,
-- which is the only place the stock check runs.
--
-- Run after 009 in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run.
-- =============================================================================

begin;

-- 1. Table -------------------------------------------------------------------
create table if not exists public.bagsakan_sales (
  id              uuid primary key default gen_random_uuid(),
  sale_group_id   uuid not null,
  farmer_id       uuid not null references public.profiles(id) on delete cascade,
  bagsakan_id     uuid not null references public.bagsakans(id) on delete restrict,
  declaration_id  uuid not null references public.crop_declarations(id) on delete cascade,
  crop_id         text not null references public.crops(id),
  quantity_kg     numeric not null check (quantity_kg > 0),
  sold_on         date not null,
  recorded_by     uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now()
);
create index if not exists bagsakan_sales_farmer_idx
  on public.bagsakan_sales(farmer_id, crop_id);
create index if not exists bagsakan_sales_bagsakan_idx
  on public.bagsakan_sales(bagsakan_id, sold_on);
create index if not exists bagsakan_sales_declaration_idx
  on public.bagsakan_sales(declaration_id);
create index if not exists bagsakan_sales_group_idx
  on public.bagsakan_sales(sale_group_id);

-- Reads are open like every other table here (AgriSense signs in through its
-- own profiles table, so every client is `anon`). Writes are not: only the
-- function below may insert, so the stock check cannot be bypassed.
alter table public.bagsakan_sales enable row level security;
drop policy if exists "bagsakan sales: anyone can read" on public.bagsakan_sales;
create policy "bagsakan sales: anyone can read"
  on public.bagsakan_sales for select to anon, authenticated using (true);
revoke insert, update, delete, truncate on public.bagsakan_sales
  from anon, authenticated;
grant select on public.bagsakan_sales to anon, authenticated;

-- 2. Views -------------------------------------------------------------------
-- One row per harvested planting: what it yielded after losses, and how much
-- of that has been sold at bagsakans.
create or replace view public.farmer_yield_lots
with (security_invoker = true) as
with harvested as (
  select pr.farmer_id,
         pr.declaration_id,
         d.crop_id,
         min(pr.harvested_on) as harvested_on,
         min(pr.created_at)   as created_at,
         sum(greatest(pr.actual_yield_kg - pr.loss_kg, 0)) as harvested_kg
    from public.production_reports pr
    join public.crop_declarations d on d.id = pr.declaration_id
   group by pr.farmer_id, pr.declaration_id, d.crop_id
), sold as (
  select declaration_id, sum(quantity_kg) as sold_kg
    from public.bagsakan_sales
   group by declaration_id
)
select h.farmer_id,
       h.declaration_id,
       h.crop_id,
       h.harvested_on,
       h.created_at,
       h.harvested_kg,
       coalesce(s.sold_kg, 0)                  as sold_kg,
       h.harvested_kg - coalesce(s.sold_kg, 0) as remaining_kg
  from harvested h
  left join sold s on s.declaration_id = h.declaration_id;

-- One row per farmer and crop: the figure each bagsakan form shows.
create or replace view public.farmer_available_yield
with (security_invoker = true) as
select farmer_id,
       crop_id,
       sum(harvested_kg)                   as harvested_kg,
       sum(sold_kg)                        as sold_kg,
       greatest(sum(remaining_kg), 0)      as available_kg
  from public.farmer_yield_lots
 group by farmer_id, crop_id;

grant select on public.farmer_yield_lots      to anon, authenticated;
grant select on public.farmer_available_yield to anon, authenticated;

-- 3. Recording a sale --------------------------------------------------------
-- p_items: [{"crop_id": "eggplant", "quantity_kg": 20}, ...]
create or replace function public.record_bagsakan_sales(
  p_farmer_id      uuid,
  p_bagsakan_id    uuid,
  p_sold_on        date,
  p_items          jsonb,
  p_recorded_by    uuid default null,
  p_sale_group_id  uuid default null
)
returns setof public.bagsakan_sales
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group      uuid := coalesce(p_sale_group_id, gen_random_uuid());
  v_item       jsonb;
  v_crop       text;
  v_crop_name  text;
  v_qty        numeric;
  v_available  numeric;
  v_left       numeric;
  v_take       numeric;
  v_lot        record;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 then
    raise exception 'Select at least one crop that was sold.'
      using errcode = 'P0001';
  end if;
  if p_sold_on is null or p_sold_on > current_date then
    raise exception 'The sale date cannot be in the future.'
      using errcode = 'P0001';
  end if;
  if not exists (select 1 from bagsakans where id = p_bagsakan_id) then
    raise exception 'This bagsakan is not registered.'
      using errcode = 'P0001';
  end if;

  -- Serialise every sale for this farmer. A second submission waits here until
  -- the first commits, then sees the reduced stock.
  perform 1 from profiles where id = p_farmer_id for update;
  if not found then
    raise exception 'This farmer is not registered.' using errcode = 'P0001';
  end if;

  -- The same submission sent again (a retry after a dropped connection):
  -- return what was recorded the first time instead of selling again.
  if exists (select 1 from bagsakan_sales where sale_group_id = v_group) then
    return query
      select * from bagsakan_sales
       where sale_group_id = v_group
       order by created_at, crop_id;
    return;
  end if;

  if (select count(*) from jsonb_array_elements(p_items))
     <> (select count(distinct e->>'crop_id') from jsonb_array_elements(p_items) e) then
    raise exception 'Each crop can be listed only once in a sale.'
      using errcode = 'P0001';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    v_crop := nullif(trim(v_item->>'crop_id'), '');
    if v_crop is null then
      raise exception 'A sold crop has no crop selected.' using errcode = 'P0001';
    end if;
    v_crop_name := coalesce((select name from crops where id = v_crop), v_crop);

    begin
      v_qty := (v_item->>'quantity_kg')::numeric;
    exception when others then
      v_qty := null;
    end;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Enter a quantity above 0 kg for %.', v_crop_name
        using errcode = 'P0001';
    end if;

    select coalesce(sum(remaining_kg), 0) into v_available
      from farmer_yield_lots
     where farmer_id = p_farmer_id and crop_id = v_crop and remaining_kg > 0;

    if v_qty > v_available then
      raise exception 'Only % kg of % is available; % kg was entered.',
        rtrim(rtrim(round(v_available, 2)::text, '0'), '.'),
        v_crop_name,
        rtrim(rtrim(round(v_qty, 2)::text, '0'), '.')
        using errcode = 'P0001';
    end if;

    -- Oldest harvest first, so each kilogram traces to its Planting ID.
    v_left := v_qty;
    for v_lot in
      select declaration_id, remaining_kg
        from farmer_yield_lots
       where farmer_id = p_farmer_id and crop_id = v_crop and remaining_kg > 0
       order by harvested_on, created_at, declaration_id
    loop
      exit when v_left <= 0;
      v_take := least(v_left, v_lot.remaining_kg);
      insert into bagsakan_sales
        (sale_group_id, farmer_id, bagsakan_id, declaration_id, crop_id,
         quantity_kg, sold_on, recorded_by)
      values
        (v_group, p_farmer_id, p_bagsakan_id, v_lot.declaration_id, v_crop,
         v_take, p_sold_on, p_recorded_by);
      v_left := v_left - v_take;
    end loop;
  end loop;

  return query
    select * from bagsakan_sales
     where sale_group_id = v_group
     order by created_at, crop_id;
end;
$$;

revoke all on function public.record_bagsakan_sales(uuid, uuid, date, jsonb, uuid, uuid) from public;
grant execute on function public.record_bagsakan_sales(uuid, uuid, date, jsonb, uuid, uuid)
  to anon, authenticated;

-- 4. A harvest cannot drop below what was already sold from it ---------------
create or replace function public.guard_sold_yield()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sold numeric;
begin
  select coalesce(sum(quantity_kg), 0) into v_sold
    from bagsakan_sales
   where declaration_id = old.declaration_id;
  if v_sold = 0 then
    return new;
  end if;
  if new.declaration_id <> old.declaration_id then
    raise exception 'This harvest already has % kg sold at bagsakans and cannot be moved to another planting.',
      rtrim(rtrim(round(v_sold, 2)::text, '0'), '.')
      using errcode = 'P0001';
  end if;
  if greatest(new.actual_yield_kg - new.loss_kg, 0) < v_sold then
    raise exception 'This harvest already has % kg sold at bagsakans; the yield after losses cannot be lower than that.',
      rtrim(rtrim(round(v_sold, 2)::text, '0'), '.')
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists production_reports_guard_sold on public.production_reports;
create trigger production_reports_guard_sold
  before update of actual_yield_kg, loss_kg, declaration_id
  on public.production_reports
  for each row execute function public.guard_sold_yield();

commit;

-- Make the API see the new table, views and function right away
notify pgrst, 'reload schema';

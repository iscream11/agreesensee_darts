-- =============================================================================
-- AgriSense — Migration 011: harvest sales (one harvest, many sales)
--
-- A planting has one harvest report (its yield and loss, entered once). What
-- was sold from it is any number of rows in `bagsakan_sales`, each with its own
-- quantity, price, channel, bagsakan and date. Remaining yield is
--
--     yield − loss − Σ sold            (view farmer_yield_lots, migration 010)
--
--   1. bagsakan_sales gains price_per_kg, sold_to_channel and buyer_name, and
--      bagsakan_id becomes optional (a sale to a trader names no bagsakan).
--   2. Existing harvest reports that have no sales rows get one, built only
--      from what the report already says (kg, price, channel, bagsakan, date),
--      so they stop showing as unsold stock and are not counted twice.
--   3. record_harvest(...) — saves the harvest report (when the planting has
--      none yet) and every sale in one transaction, refuses sold + lost above
--      the yield, keeps the report's summary price/channel/bagsakan in step,
--      and marks the planting harvested. Same lock and retry rules as
--      record_bagsakan_sales.
--   4. record_bagsakan_sales(...) is replaced so the earlier per-bagsakan form
--      records a price too.
--
-- Run after 010 in Supabase Dashboard -> SQL Editor -> New Query -> Run.
-- Safe to re-run.
-- =============================================================================

begin;

-- 1. Columns -------------------------------------------------------------------
alter table public.bagsakan_sales
  add column if not exists price_per_kg numeric
    check (price_per_kg is null or price_per_kg >= 0),
  add column if not exists sold_to_channel sales_channel not null default 'bagsakan',
  add column if not exists buyer_name text;

alter table public.bagsakan_sales alter column bagsakan_id drop not null;

-- 2. Existing reports become one sale each --------------------------------------
-- Only reports with something left after losses, and only those not already
-- covered by a sale. Nothing is invented: every value is the report's own.
insert into public.bagsakan_sales
  (sale_group_id, farmer_id, bagsakan_id, declaration_id, crop_id, quantity_kg,
   price_per_kg, sold_to_channel, buyer_name, sold_on, recorded_by)
select gen_random_uuid(), pr.farmer_id, pr.bagsakan_id, pr.declaration_id,
       d.crop_id, pr.actual_yield_kg - pr.loss_kg, pr.actual_price_per_kg,
       pr.sold_to_channel, pr.buyer_name, pr.harvested_on, pr.recorded_by
  from public.production_reports pr
  join public.crop_declarations d on d.id = pr.declaration_id
 where pr.actual_yield_kg - pr.loss_kg > 0
   and not exists (select 1 from public.bagsakan_sales s
                    where s.declaration_id = pr.declaration_id);

-- 3. Recording a harvest and its sales -----------------------------------------
-- p_lines: [{
--   "declaration_id": "...", "yield_kg": 50, "loss_kg": 2,
--   "sales": [{"quantity_kg": 40, "price_per_kg": 30,
--              "channel": "bagsakan", "bagsakan_id": "...",
--              "buyer_name": null, "sold_on": "2026-12-29"}]
-- }]
-- yield_kg and loss_kg are read only when the planting has no harvest report
-- yet; an existing report keeps its yield and loss.
create or replace function public.record_harvest(
  p_farmer_id     uuid,
  p_harvest_date  date,
  p_lines         jsonb,
  p_notes         text default null,
  p_recorded_by   uuid default null,
  p_sale_group_id uuid default null
)
returns setof public.bagsakan_sales
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group     uuid := coalesce(p_sale_group_id, gen_random_uuid());
  v_line      jsonb;
  v_sale      jsonb;
  v_decl      public.crop_declarations%rowtype;
  v_report    public.production_reports%rowtype;
  v_name      text;
  v_yield     numeric;
  v_loss      numeric;
  v_qty       numeric;
  v_price     numeric;
  v_channel   sales_channel;
  v_hub       uuid;
  v_sold_on   date;
  v_new_total numeric;
  v_sold_prev numeric;
  v_net       numeric;
  v_top       public.bagsakan_sales%rowtype;
  v_top_hub   public.bagsakan_sales%rowtype;
begin
  if p_lines is null or jsonb_typeof(p_lines) <> 'array'
     or jsonb_array_length(p_lines) = 0 then
    raise exception 'Select at least one crop that was harvested.'
      using errcode = 'P0001';
  end if;
  if p_harvest_date is null or p_harvest_date > current_date then
    raise exception 'The harvest date cannot be in the future.'
      using errcode = 'P0001';
  end if;

  -- One farmer's submissions run one after the other.
  perform 1 from profiles where id = p_farmer_id for update;
  if not found then
    raise exception 'This farmer is not registered.' using errcode = 'P0001';
  end if;

  -- The same submission sent again: return what it recorded the first time.
  if exists (select 1 from bagsakan_sales where sale_group_id = v_group) then
    return query
      select * from bagsakan_sales where sale_group_id = v_group
       order by created_at, crop_id;
    return;
  end if;

  for v_line in select value from jsonb_array_elements(p_lines) loop
    begin
      select * into v_decl from crop_declarations
       where id = (v_line->>'declaration_id')::uuid and farmer_id = p_farmer_id;
    exception when others then
      raise exception 'A harvested planting is not valid.' using errcode = 'P0001';
    end;
    if not found then
      raise exception 'A harvested planting does not belong to this farmer.'
        using errcode = 'P0001';
    end if;
    v_name := coalesce((select name from crops where id = v_decl.crop_id),
                       v_decl.crop_id);

    if v_line->'sales' is null or jsonb_typeof(v_line->'sales') <> 'array'
       or jsonb_array_length(v_line->'sales') = 0 then
      raise exception 'Add at least one sale for %.', v_name
        using errcode = 'P0001';
    end if;

    -- The harvest report: created once, with the yield and loss entered now.
    select * into v_report from production_reports
     where declaration_id = v_decl.id for update;
    if not found then
      begin v_yield := (v_line->>'yield_kg')::numeric;
      exception when others then v_yield := null; end;
      begin v_loss := coalesce((v_line->>'loss_kg')::numeric, 0);
      exception when others then v_loss := null; end;
      if v_yield is null or v_yield <= 0 then
        raise exception 'Enter the actual yield of % (above 0 kg).', v_name
          using errcode = 'P0001';
      end if;
      if v_loss is null or v_loss < 0 then
        raise exception 'The loss of % cannot be negative.', v_name
          using errcode = 'P0001';
      end if;
      insert into production_reports
        (declaration_id, farmer_id, actual_yield_kg, actual_price_per_kg,
         harvested_on, loss_kg, sold_to_channel, recorded_by, notes)
      values
        (v_decl.id, p_farmer_id, v_yield, 0, p_harvest_date, v_loss,
         'bagsakan', p_recorded_by, nullif(trim(coalesce(p_notes, '')), ''))
      returning * into v_report;
    end if;

    -- Check every sale before writing any.
    v_new_total := 0;
    for v_sale in select value from jsonb_array_elements(v_line->'sales') loop
      begin v_qty := (v_sale->>'quantity_kg')::numeric;
      exception when others then v_qty := null; end;
      begin v_price := (v_sale->>'price_per_kg')::numeric;
      exception when others then v_price := null; end;
      begin v_sold_on := (v_sale->>'sold_on')::date;
      exception when others then v_sold_on := null; end;
      begin v_channel := (v_sale->>'channel')::sales_channel;
      exception when others then v_channel := null; end;

      if v_qty is null or v_qty <= 0 then
        raise exception 'Enter a quantity sold above 0 kg for %.', v_name
          using errcode = 'P0001';
      end if;
      if v_price is null or v_price <= 0 then
        raise exception 'Enter a selling price above 0 for %.', v_name
          using errcode = 'P0001';
      end if;
      if v_sold_on is null or v_sold_on > current_date then
        raise exception 'The sale date for % cannot be empty or in the future.', v_name
          using errcode = 'P0001';
      end if;
      if v_channel is null then
        raise exception 'Choose where % was sold.', v_name using errcode = 'P0001';
      end if;
      if v_channel = 'bagsakan' then
        begin v_hub := (v_sale->>'bagsakan_id')::uuid;
        exception when others then v_hub := null; end;
        if v_hub is null or not exists (select 1 from bagsakans where id = v_hub) then
          raise exception 'Choose which bagsakan % was sold at.', v_name
            using errcode = 'P0001';
        end if;
      end if;
      v_new_total := v_new_total + v_qty;
    end loop;

    select coalesce(sum(quantity_kg), 0) into v_sold_prev
      from bagsakan_sales where declaration_id = v_decl.id;
    v_net := greatest(v_report.actual_yield_kg - v_report.loss_kg, 0);
    if v_sold_prev + v_new_total > v_net + 0.000001 then
      raise exception 'Sold plus lost cannot exceed the % kg harvested of %: % kg is left to sell, % kg was entered.',
        rtrim(rtrim(round(v_report.actual_yield_kg, 2)::text, '0'), '.'),
        v_name,
        rtrim(rtrim(round(greatest(v_net - v_sold_prev, 0), 2)::text, '0'), '.'),
        rtrim(rtrim(round(v_new_total, 2)::text, '0'), '.')
        using errcode = 'P0001';
    end if;

    for v_sale in select value from jsonb_array_elements(v_line->'sales') loop
      v_channel := (v_sale->>'channel')::sales_channel;
      v_hub := case when v_channel = 'bagsakan'
                    then (v_sale->>'bagsakan_id')::uuid else null end;
      insert into bagsakan_sales
        (sale_group_id, farmer_id, bagsakan_id, declaration_id, crop_id,
         quantity_kg, price_per_kg, sold_to_channel, buyer_name, sold_on,
         recorded_by)
      values
        (v_group, p_farmer_id, v_hub, v_decl.id, v_decl.crop_id,
         (v_sale->>'quantity_kg')::numeric, (v_sale->>'price_per_kg')::numeric,
         v_channel, nullif(trim(coalesce(v_sale->>'buyer_name', '')), ''),
         (v_sale->>'sold_on')::date, p_recorded_by);
    end loop;

    -- Keep the report's own summary in step with its sales, so every screen
    -- that still reads the report shows the weighted price and the main outlet.
    select * into v_top from bagsakan_sales
     where declaration_id = v_decl.id
     order by quantity_kg desc, sold_on desc limit 1;
    select * into v_top_hub from bagsakan_sales
     where declaration_id = v_decl.id and bagsakan_id is not null
     order by quantity_kg desc, sold_on desc limit 1;
    update production_reports pr
       set actual_price_per_kg = coalesce((
             select sum(quantity_kg * price_per_kg) / nullif(sum(quantity_kg), 0)
               from bagsakan_sales
              where declaration_id = v_decl.id and price_per_kg is not null), 0),
           sold_to_channel = v_top.sold_to_channel,
           bagsakan_id     = case when v_top.sold_to_channel = 'bagsakan'
                                  then v_top.bagsakan_id else null end,
           buyer_name      = v_top.buyer_name
     where pr.id = v_report.id;

    update crop_declarations
       set status = 'harvested',
           bagsakan_id = coalesce(v_top_hub.bagsakan_id, bagsakan_id)
     where id = v_decl.id;
  end loop;

  return query
    select * from bagsakan_sales where sale_group_id = v_group
     order by created_at, crop_id;
end;
$$;

revoke all on function public.record_harvest(uuid, date, jsonb, text, uuid, uuid) from public;
grant execute on function public.record_harvest(uuid, date, jsonb, text, uuid, uuid)
  to anon, authenticated;

-- 4. The per-bagsakan form records a price too ---------------------------------
-- p_items: [{"crop_id": "eggplant", "quantity_kg": 20, "price_per_kg": 30}, ...]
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
  v_price      numeric;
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

  perform 1 from profiles where id = p_farmer_id for update;
  if not found then
    raise exception 'This farmer is not registered.' using errcode = 'P0001';
  end if;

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
    begin
      v_price := (v_item->>'price_per_kg')::numeric;
    exception when others then
      v_price := null;
    end;
    if v_price is null or v_price <= 0 then
      raise exception 'Enter a selling price above 0 for %.', v_crop_name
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
         quantity_kg, price_per_kg, sold_to_channel, sold_on, recorded_by)
      values
        (v_group, p_farmer_id, p_bagsakan_id, v_lot.declaration_id, v_crop,
         v_take, v_price, 'bagsakan', p_sold_on, p_recorded_by);
      v_left := v_left - v_take;
    end loop;
  end loop;

  return query
    select * from bagsakan_sales where sale_group_id = v_group
     order by created_at, crop_id;
end;
$$;

commit;

-- Make the API see the new columns and function right away
notify pgrst, 'reload schema';

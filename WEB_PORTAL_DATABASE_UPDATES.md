# AgriSense Web Portal (`lansmasigon/Agreesense`) — Database & Schema Update Guide

This document details all database table names, column changes, enum updates, and new features required to keep the **AgriSense Web Portal** (`https://github.com/lansmasigon/Agreesense`) in sync with the current Supabase schema (`schema.sql`, `002_adviser_revisions.sql`, and `003_bagsakan_and_technician_mobile.sql`).

---

## 1. Quick SQL Patch to Run in Supabase First (PostgREST Join Fix)

The Web Portal frequently uses PostgREST embedded joins between `crop_declarations` and `profiles` without specifying a foreign-key constraint name:
```dart
// Web Portal: dashboard_screen.dart, supply_chain_screen.dart, reports_screen.dart, logbook_screen.dart
supabase.from('crop_declarations').select('..., profiles(first_name, last_name, id)')
supabase.from('profiles').select('..., crop_declarations(...)')
```

If `crop_declarations` has **two** foreign keys pointing to `profiles` (`farmer_id` and `recorded_by`), PostgREST throws error **`PGRST201: Could not embed because more than one relationship was found for 'crop_declarations' and 'profiles'`**.

Run these two lines in your **Supabase SQL Editor** (already added to `003_bagsakan_and_technician_mobile.sql`) so `farmer_id` remains the only foreign key constraint to `profiles`:

```sql
alter table public.crop_declarations
  drop constraint if exists crop_declarations_recorded_by_fkey;

alter table public.production_reports
  drop constraint if exists production_reports_recorded_by_fkey;
```

---

## 2. Table Name Comparison (Web Portal vs. Supabase)

All existing core **table names** in the Web Portal match the Supabase database, with **3 new tables** now available for the Web Portal to query:

| Supabase Table Name | Used in Web Portal? | Status & Notes |
| :--- | :---: | :--- |
| `public.profiles` | Yes | **Matches.** Now includes `rsbsa_number`, `verification`, `verified_by`, `verified_at`, and `default_bagsakan_id`. |
| `public.farms` | Yes | **Matches.** (`id`, `owner_id`, `name`, `barangay`, `total_area_ha`, `soil_type`). |
| `public.crops` | Yes | **Matches.** (`id`, `name`, `growth_duration_days`, `baseline_yield_per_ha`, `baseline_price_per_kg`, `projected_demand_tons`). |
| `public.crop_declarations` | Yes | **Table name matches**, but **status enum values** changed and new `bagsakan_id` & `recorded_by` columns were added (see Section 3). |
| `public.production_reports` | Yes | **Table name matches**, now includes `bagsakan_id`, `recorded_by`, `sold_to_channel`, and `buyer_name` (see Section 3). |
| `public.cooperatives` | Yes | **Table name matches**, but Web Portal reads `coop['location']` instead of `coop['barangay']` (see Section 3). |
| `public.market_channels` | Yes | **Table name matches**, but Web Portal reads `mc['location']` which does not exist in DB (see Section 3). |
| `public.calamity_reports` | Yes | **Table name matches**, but Web Portal checks legacy status strings (`approved`/`validated`/`rejected`) instead of `verification_status` enum values (see Section 3). |
| `public.market_prices` | Yes | **Matches.** (`id`, `crop_id`, `price_per_kg`, `recorded_on`, `market`). |
| `public.demand_baselines` | Yes | **Matches.** (`crop_id`, `annual_demand_tons`, `updated_at`). |
| **`public.logbook_entries`** | **No** | **Needs to be added to the Web Portal's logbook.** What farmers did, including every activity they tick on their crop calendar (see Section 3.C). |
| `public.planned_activities` | No | Optional. The crop calendar itself: `status` (`pending`/`done`/`skipped`), `scheduled_on`, `completed_on`, `logbook_entry_id`. |
| **`public.bagsakans`** | **NEW** | **Needs to be added to Web Portal.** Stores trading posts registered by Technicians/MAO and per-crop 90-day demand (`crop_demand_tons` JSONB). |
| **`public.demand_signals`** | **NEW** | **Optional for Web Portal.** Stores time-bounded crop demand commitments declared by cooperatives. |
| **`public.barangay_assignments`** | **NEW** | **Optional for Web Portal.** Stores Technician / BAW coverage per barangay. |

---

## 3. File-by-File Updates Needed in the Web Portal

### A. `lib/features/admin/supply_chain_screen.dart`

1. **Fix `cooperatives` and `market_channels` column names (`location` → `barangay` / `contact`):**
   * **Line 323:** Replace `coop['location'] ?? 'Location N/A'` with:
     ```dart
     Text(coop['barangay'] ?? 'Barangay N/A', ...)
     ```
   * **Line 376:** Replace `mc['location'] ?? 'Location N/A'` with:
     ```dart
     Text('${mc['capacity_tons'] ?? 0}t capacity • ${mc['contact'] ?? 'No contact'}', ...)
     ```

2. **Stop overwriting `sold_to_channel == 'bagsakan'`:**
   * **Lines 72–75 & 129–132:** The Web Portal currently converts `'bagsakan'` into `'association_surplus_buy_back'`:
     ```dart
     // REMOVE THIS OVERRIDE:
     if (channel == 'bagsakan') {
       channel = 'association_surplus_buy_back';
     }
     ```
   * Keep `'bagsakan'` as its own monitored channel (`final isMonitored = channel == 'bagsakan' || channel == 'cooperative' || channel == 'direct_market';`).

3. **Query `public.bagsakans` to show Bagsakan Demand vs. Farmer Supply:**
   * Query the new `bagsakans` table and include `bagsakan_id` in `crop_declarations` and `production_reports`:
     ```dart
     final bagsakansRes = await supabase.from('bagsakans').select().order('name');

     final declarationsRes = await supabase
         .from('crop_declarations')
         .select('id, farmer_id, crop_id, barangay, area_ha, expected_harvest_date, expected_yield_kg, status, bagsakan_id, recorded_by')
         .neq('status', 'cancelled');

     final reportsRes = await supabase
         .from('production_reports')
         .select('declaration_id, farmer_id, actual_yield_kg, loss_kg, sold_to_channel, buyer_name, bagsakan_id, recorded_by, actual_price_per_kg, harvested_on');
     ```
   * Each row in `bagsakans` has:
     * `id` (`uuid`)
     * `name` (`text`, e.g., `"Tubungan Municipal Bagsakan"`)
     * `barangay` (`text`)
     * `capacity_tons` (`numeric`)
     * `crop_demand_tons` (`Map<String, dynamic>` JSONB mapping `crop_id` → 90-day demand in tons, e.g. `{"ampalaya": 14, "eggplant": 18, ...}`)
   * Grouping active `crop_declarations` (`status == 'active'`) by `bagsakan_id` and `crop_id` gives **Expected Next-Cycle Farmer Supply per Bagsakan**, and grouping `production_reports` by `bagsakan_id` and `crop_id` gives **Recorded Actual Deliveries (*Gn Bagsak*) per Bagsakan**.

---

### B. `lib/features/admin/reports_screen.dart`

1. **Update `declaration_status` enum values (`active`, `harvested`, `cancelled`):**
   * **Lines 48–53:** The database retired the old approval-chain statuses (`pending`, `accepted`, `approved_by_baw`, `rejected`) in `002_adviser_revisions.sql`. Update the status map to match the live enum:
     ```dart
     Map<String, int> declarationStatus = {
       'active': 0,
       'harvested': 0,
       'cancelled': 0,
     };
     ```
   * **Lines 60–65:** Default to `'active'` instead of `'pending'`:
     ```dart
     final status = row['status'] as String? ?? 'active';
     final statusKey = declarationStatus.containsKey(status) ? status : 'active';
     declarationStatus[statusKey] = (declarationStatus[statusKey] ?? 0) + 1;
     ```

2. **Use `row['barangay']` directly from `crop_declarations`:**
   * **Line 42 & Line 73:** `crop_declarations` has its own `barangay` column (`row['barangay']`), which is more accurate than `row['profiles']?['barangay']`:
     ```dart
     final res = await supabase
         .from('crop_declarations')
         .select('area_ha, status, created_at, crop_id, barangay, bagsakan_id');
     // ...
     final brgy = (row['barangay'] as String?) ?? 'Unknown';
     ```

---

### C. `lib/features/admin/logbook_screen.dart`

1. **Include Bagsakan & Technician-recorded fields in Farmer Logbook query:**
   * **Lines 8–11:** Update the query to also fetch `rsbsa_number`, `verification`, `default_bagsakan_id`, and `production_reports`:
     ```dart
     final res = await supabase
         .from('profiles')
         .select(
           'id, first_name, last_name, barangay, contact_number, rsbsa_number, verification, default_bagsakan_id, '
           'farms(total_area_ha, name, soil_type), '
           'crop_declarations(id, crop_id, variety, barangay, area_ha, planting_date, expected_harvest_date, created_at, status, expected_yield_kg, projected_price_per_kg, bagsakan_id, recorded_by), '
           'production_reports(declaration_id, actual_yield_kg, actual_price_per_kg, harvested_on, sold_to_channel, buyer_name, bagsakan_id, recorded_by), '
           'calamity_reports(type, affected_area_ha, estimated_loss_value, occurred_on, status)'
         )
         .eq('role', 'farmer');
     ```

2. **Update `_getStatusColor` for the new `declaration_status` values:**
   * **Lines 53–58:**
     ```dart
     Color _getStatusColor(String? status) {
       if (status == 'active') return AppColors.primary;
       if (status == 'harvested') return AppColors.information;
       if (status == 'cancelled') return AppColors.danger;
       return AppColors.warning;
     }
     ```

3. **Show the activities farmers log (`public.logbook_entries`):**
   * This screen reads declarations, harvests, and calamities, so an activity a farmer ticks on the mobile crop calendar does not appear here yet. Each tick is one row in `logbook_entries`:
     ```dart
     final entries = await supabase
         .from('logbook_entries')
         .select(
           'id, activity, title, performed_on, input_used, quantity, unit, details, planned_activity_id, '
           'farmer:profiles!logbook_entries_farmer_id_fkey(id, first_name, last_name, barangay), '
           'declaration:crop_declarations!logbook_entries_declaration_id_fkey(id, crop_id, variety)'
         )
         .order('performed_on', ascending: false)
         .limit(1000);
     ```
   * Keep the names after `!`. They say which foreign key to follow, as in Section 1.
   * `performed_on` is the date the farmer says it was done. `planned_activity_id` is set when the entry came from the crop calendar.
   * `declaration`, `input_used`, `quantity`, `unit`, and `details` can be null. A plain tick records no input, so show those as "Not recorded".
   * When a farmer unticks an activity its row is deleted, so read the table again instead of keeping a copy.
   * The mobile app does not show a farmer's costs to the MAO, so `cost` and `expense_id` are left out of the query.
   * Not tried in the Web Portal itself: its code is not in this repository.

---

### D. `lib/features/admin/calamities_screen.dart`

1. **Match `verification_status` enum values in `public.calamity_reports`:**
   * The database enum `verification_status` has values:
     * `'submitted'`
     * `'under_review'`
     * `'verified'`
     * `'endorsed'`
     * `'declined'`
   * **Lines 322–326:** Update `_buildStatusCell`:
     ```dart
     Color color = AppColors.warning;
     final s = status.toLowerCase();
     if (s == 'verified' || s == 'endorsed') color = AppColors.primary;
     if (s == 'declined') color = AppColors.danger;
     ```
   * **Lines 455–471:** Persist the status update to Supabase when the MAO clicks **Reject** (`'declined'`) or **Validate & Approve** (`'verified'`):
     ```dart
     // Reject button:
     await ref.read(supabaseClientProvider)
         .from('calamity_reports')
         .update({'status': 'declined'})
         .eq('id', report['id']);
     ref.invalidate(incidentReportsProvider);

     // Validate & Approve button:
     await ref.read(supabaseClientProvider)
         .from('calamity_reports')
         .update({'status': 'verified'})
         .eq('id', report['id']);
     ref.invalidate(incidentReportsProvider);
     ```

---

### E. `lib/features/admin/reference_data_screen.dart`

1. **Add a 4th tab for `Bagsakans` (`public.bagsakans`):**
   * In `referenceDataProvider`, also query:
     ```dart
     final bagsakansRes = await supabase.from('bagsakans').select().order('name');
     ```
   * Display columns: `['name', 'barangay', 'capacity_tons', 'contact_person', 'contact_number', 'notes']`.

---

### F. MAO crop monitoring table — Planting IDs (migration 008)

Run [`supabase/migrations/008_planting_ids_and_cycles.sql`](supabase/migrations/008_planting_ids_and_cycles.sql) first. Every planting in `crop_declarations` then has a permanent `planting_id` (`PLT-2026-000001`) and a `cycle_number` (1, 2, 3 … per farmer + farm + crop). Both are issued by the database, so the web portal never generates or edits them.

1. **Read the table from the `planting_monitor` view** instead of joining `crop_declarations`, `profiles`, `farms`, `crops` and `production_reports` yourself. It is read-only and has one row per planting:
   ```dart
   final rows = await supabase
       .from('planting_monitor')
       .select()
       .order('planting_id');
   ```
   | Column on screen | View column |
   | :--- | :--- |
   | Planting ID | `planting_id` |
   | Farmer Name | `farmer_name` (also `rsbsa_number`, `provisional_reference`, `contact_number`) |
   | Crop Name | `crop_name` (`crop_id` is the crop type, not the planting) |
   | Barangay | `barangay` |
   | Farm Area | `area_planted_ha` (area of this planting); `farm_total_area_ha` (whole farm) |
   | Planting Date | `planting_date` |
   | Expected Harvest Date | `expected_harvest_date` |
   | Expected Yield | `expected_yield_kg` |
   | Cycle | `cycle_number` |
   | Actual Yield | `actual_yield_kg` (null until the harvest is reported); also `loss_kg`, `harvested_on` |
   | Status | `crop_status` (`active` / `harvested` / `cancelled`) |

2. **Detail view — when a Planting ID is selected:**
   ```dart
   final planting = await supabase
       .from('planting_monitor')
       .select()
       .eq('planting_id', plantingId)
       .single();
   ```
   For the farmer's earlier cycles of the same crop (historical yields):
   ```dart
   final cycles = await supabase
       .from('planting_monitor')
       .select('planting_id, cycle_number, planting_date, actual_yield_kg')
       .eq('farmer_id', planting['farmer_id'])
       .eq('farm_id', planting['farm_id'])
       .eq('crop_id', planting['crop_id'])
       .order('cycle_number');
   ```

3. **Read-only.** The view refuses writes. This phase does not change validation: the portal displays plantings and does not create, copy or update them.

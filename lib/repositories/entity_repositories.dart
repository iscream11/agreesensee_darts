import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/cache/local_cache.dart';
import '../core/logic/available_yield.dart';
import '../core/logic/harvest_submission.dart';
import '../core/utils/parsing.dart';
import '../models/bagsakan.dart';
import '../models/bagsakan_sale.dart';
import '../models/barangay_assignment.dart';
import '../models/calamity_report.dart';
import '../models/cooperative.dart';
import '../models/crop_declaration.dart';
import '../models/demand_signal.dart';
import '../models/expense.dart';
import '../models/farm.dart';
import '../models/logbook_entry.dart';
import '../models/planned_activity.dart';
import '../models/production_report.dart';
import 'synced_repository.dart';

/// Farms (`farms` table) owned by farmers.
class FarmRepository extends SyncedRepository<Farm> {
  FarmRepository({required super.client, required LocalCache cache})
      : super(
          table: 'farms',
          store: CollectionStore<Farm>(
            cache: cache,
            key: 'farms',
            toMap: (f) => f.toMap(),
            fromMap: Farm.fromMap,
            idOf: (f) => f.id,
          ),
        );

  Future<List<Farm>> forOwner(String ownerId) =>
      fetchAll(column: 'owner_id', equals: ownerId, orderBy: 'created_at');

  Future<List<Farm>> all() => fetchAll(orderBy: 'created_at');
}

/// Crop declarations (`crop_declarations` table).
class DeclarationRepository extends SyncedRepository<CropDeclaration> {
  DeclarationRepository({required super.client, required LocalCache cache})
      : super(
          table: 'crop_declarations',
          store: CollectionStore<CropDeclaration>(
            cache: cache,
            key: 'crop_declarations',
            toMap: (d) => d.toMap(),
            fromMap: CropDeclaration.fromMap,
            idOf: (d) => d.id,
          ),
        );

  Future<List<CropDeclaration>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'created_at');

  /// All active declarations across farmers — used by the cooperative supply
  /// dashboard and the municipal saturation analysis.
  Future<List<CropDeclaration>> all() => fetchAll(orderBy: 'planting_date');

  /// Declarations within a barangay (cooperative scope).
  Future<List<CropDeclaration>> forBarangay(String barangay) =>
      fetchAll(column: 'barangay', equals: barangay, orderBy: 'planting_date');

  /// The planting with this Planting ID (`PLT-2026-000001`), or null if there
  /// is none. Offline, only plantings already synced to this device are found.
  Future<CropDeclaration?> byPlantingId(String plantingId) async {
    final rows = await fetchAll(
        column: 'planting_id', equals: plantingId.trim().toUpperCase());
    return rows.isEmpty ? null : rows.first;
  }

  /// Every cycle of [cropId] that [farmerId] has planted on [farmId], first
  /// cycle first. Each is its own record with its own harvest, so a new cycle
  /// never replaces an earlier one.
  Future<List<CropDeclaration>> cycleHistory({
    required String farmerId,
    required String farmId,
    required String cropId,
  }) async {
    final cycles = (await forFarmer(farmerId))
        .where((d) => d.farmId == farmId && d.cropId == cropId)
        .toList()
      ..sort((a, b) {
        final byCycle = (a.cycleNumber ?? 1 << 30)
            .compareTo(b.cycleNumber ?? 1 << 30);
        return byCycle != 0 ? byCycle : a.plantingDate.compareTo(b.plantingDate);
      });
    return cycles;
  }
}

/// Expenses (`expenses` table) feeding the P&L ledger.
class ExpenseRepository extends SyncedRepository<Expense> {
  ExpenseRepository({required super.client, required LocalCache cache})
      : super(
          table: 'expenses',
          store: CollectionStore<Expense>(
            cache: cache,
            key: 'expenses',
            toMap: (e) => e.toMap(),
            fromMap: Expense.fromMap,
            idOf: (e) => e.id,
          ),
        );

  Future<List<Expense>> forDeclaration(String declarationId) => fetchAll(
      column: 'declaration_id', equals: declarationId, orderBy: 'incurred_on');

  Future<List<Expense>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'incurred_on');
}

/// Production reports (`production_reports` table) — realized harvest results.
class ProductionRepository extends SyncedRepository<ProductionReport> {
  ProductionRepository({required super.client, required LocalCache cache})
      : super(
          table: 'production_reports',
          store: CollectionStore<ProductionReport>(
            cache: cache,
            key: 'production_reports',
            toMap: (p) => p.toMap(),
            fromMap: ProductionReport.fromMap,
            idOf: (p) => p.id,
          ),
        );

  Future<List<ProductionReport>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'harvested_on');

  Future<List<ProductionReport>> all() => fetchAll(orderBy: 'harvested_on');

  Future<ProductionReport?> forDeclaration(String declarationId) async {
    final list =
        await fetchAll(column: 'declaration_id', equals: declarationId);
    return list.isEmpty ? null : list.first;
  }
}

/// Logbook entries (`logbook_entries` table) — agronomic events.
class LogbookRepository extends SyncedRepository<LogbookEntry> {
  LogbookRepository({required super.client, required LocalCache cache})
      : super(
          table: 'logbook_entries',
          store: CollectionStore<LogbookEntry>(
            cache: cache,
            key: 'logbook_entries',
            toMap: (e) => e.toMap(),
            fromMap: LogbookEntry.fromMap,
            idOf: (e) => e.id,
          ),
        );

  Future<List<LogbookEntry>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'performed_on');

  /// How many entries [recent] returns at most: what Supabase sends for one
  /// request. A single crop has up to 53 scheduled activities, so the farmers of
  /// one municipality pass this within a season.
  static const recentLimit = 1000;

  /// The latest entries of all farmers, for the MAO and cooperative portals.
  /// [forFarmer] gives one farmer's whole logbook.
  Future<List<LogbookEntry>> recent() =>
      fetchAll(orderBy: 'performed_on', limit: recentLimit);
}

/// Calamity reports (`calamity_reports` table) — incident reporting.
class CalamityRepository extends SyncedRepository<CalamityReport> {
  CalamityRepository({required super.client, required LocalCache cache})
      : super(
          table: 'calamity_reports',
          store: CollectionStore<CalamityReport>(
            cache: cache,
            key: 'calamity_reports',
            toMap: (c) => c.toMap(),
            fromMap: CalamityReport.fromMap,
            idOf: (c) => c.id,
          ),
        );

  Future<List<CalamityReport>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'occurred_on');

  /// Every farmer's reports — the review queue for technicians and the MAO.
  Future<List<CalamityReport>> all() => fetchAll(orderBy: 'occurred_on');

  Future<List<CalamityReport>> forBarangay(String barangay) =>
      fetchAll(column: 'barangay', equals: barangay, orderBy: 'occurred_on');
}

/// Cooperatives (`cooperatives` table).
class CooperativeRepository extends SyncedRepository<Cooperative> {
  CooperativeRepository({required super.client, required LocalCache cache})
      : super(
          table: 'cooperatives',
          store: CollectionStore<Cooperative>(
            cache: cache,
            key: 'cooperatives',
            toMap: (c) => c.toMap(),
            fromMap: Cooperative.fromMap,
            idOf: (c) => c.id,
          ),
        );

  Future<Cooperative?> byId(String id) async {
    final list = await fetchAll();
    for (final c in list) {
      if (c.id == id) return c;
    }
    return null;
  }
}

/// Market channels / buy-back programs (`market_channels` table).
class MarketChannelRepository extends SyncedRepository<MarketChannel> {
  MarketChannelRepository({required super.client, required LocalCache cache})
      : super(
          table: 'market_channels',
          store: CollectionStore<MarketChannel>(
            cache: cache,
            key: 'market_channels',
            toMap: (c) => c.toMap(),
            fromMap: MarketChannel.fromMap,
            idOf: (c) => c.id,
          ),
        );

  Future<List<MarketChannel>> forCooperative(String cooperativeId) =>
      fetchAll(column: 'cooperative_id', equals: cooperativeId);
}

/// Scheduled crop-calendar operations (`planned_activities` table).
class PlannedActivityRepository extends SyncedRepository<PlannedActivity> {
  PlannedActivityRepository({required super.client, required LocalCache cache})
      : super(
          table: 'planned_activities',
          store: CollectionStore<PlannedActivity>(
            cache: cache,
            key: 'planned_activities',
            toMap: (a) => a.toMap(),
            fromMap: PlannedActivity.fromMap,
            idOf: (a) => a.id,
          ),
        );

  Future<List<PlannedActivity>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'scheduled_on');

  Future<List<PlannedActivity>> forDeclaration(String declarationId) => fetchAll(
      column: 'declaration_id',
      equals: declarationId,
      orderBy: 'scheduled_on');

  /// Persist a freshly-generated plan in one pass.
  Future<void> saveAll(List<PlannedActivity> activities) async {
    for (final a in activities) {
      await save(a);
    }
  }

  Future<void> removeForDeclaration(String declarationId) async {
    final existing = await forDeclaration(declarationId);
    for (final a in existing) {
      await remove(a.id);
    }
  }
}

/// Demand cooperatives declare against crops (`demand_signals` table) — the
/// numerator-side correction that makes the saturation denominator verifiable.
class DemandSignalRepository extends SyncedRepository<DemandSignal> {
  DemandSignalRepository({required super.client, required LocalCache cache})
      : super(
          table: 'demand_signals',
          store: CollectionStore<DemandSignal>(
            cache: cache,
            key: 'demand_signals',
            toMap: (d) => d.toMap(),
            fromMap: DemandSignal.fromMap,
            idOf: (d) => d.id,
          ),
        );

  Future<List<DemandSignal>> forCooperative(String cooperativeId) => fetchAll(
      column: 'cooperative_id',
      equals: cooperativeId,
      orderBy: 'period_start');

  /// Every cooperative's signals — the municipal demand picture.
  Future<List<DemandSignal>> all() => fetchAll(orderBy: 'period_start');
}

/// Technician / BAW assignments per barangay (`barangay_assignments` table).
class BarangayAssignmentRepository
    extends SyncedRepository<BarangayAssignment> {
  BarangayAssignmentRepository(
      {required super.client, required LocalCache cache})
      : super(
          table: 'barangay_assignments',
          store: CollectionStore<BarangayAssignment>(
            cache: cache,
            key: 'barangay_assignments',
            toMap: (a) => a.toMap(),
            fromMap: BarangayAssignment.fromMap,
            idOf: (a) => a.id,
          ),
        );

  Future<List<BarangayAssignment>> forBarangay(String barangay) =>
      fetchAll(column: 'barangay', equals: barangay);
}

/// Bagsakan trading posts (`bagsakans` table) — registered by technicians/MAO
/// based on farmer interviews to track per-bagsakan supply vs. demand.
class BagsakanRepository extends SyncedRepository<Bagsakan> {
  BagsakanRepository({required super.client, required LocalCache cache})
      : super(
          table: 'bagsakans',
          store: CollectionStore<Bagsakan>(
            cache: cache,
            key: 'bagsakans',
            toMap: (b) => b.toMap(),
            fromMap: Bagsakan.fromMap,
            idOf: (b) => b.id,
          ),
        );

  Future<List<Bagsakan>> all() => fetchAll(orderBy: 'name', ascending: true);

  Future<Bagsakan?> byId(String id) async {
    final list = await all();
    for (final b in list) {
      if (b.id == id) return b;
    }
    return null;
  }
}

/// Sales of harvested produce at bagsakans (`bagsakan_sales` table).
///
/// The table is read-only to the app. In live mode a sale goes in only through
/// the `record_bagsakan_sales` database function (migration 010), which checks
/// the stock, deducts and records in one transaction. In offline demo mode the
/// device store is the system of record and [AvailableYield] does the same
/// check before [storeLocally] writes the rows.
class BagsakanSaleRepository extends SyncedRepository<BagsakanSale> {
  BagsakanSaleRepository({required super.client, required LocalCache cache})
      : super(
          table: 'bagsakan_sales',
          store: CollectionStore<BagsakanSale>(
            cache: cache,
            key: 'bagsakan_sales',
            toMap: (s) => s.toMap(),
            fromMap: BagsakanSale.fromMap,
            idOf: (s) => s.id,
          ),
        );

  static const _rpc = 'record_bagsakan_sales';

  Future<List<BagsakanSale>> all() => fetchAll(orderBy: 'sold_on');

  Future<List<BagsakanSale>> forDeclaration(String declarationId) => fetchAll(
      column: 'declaration_id', equals: declarationId, orderBy: 'sold_on');

  Future<List<BagsakanSale>> forFarmer(String farmerId) =>
      fetchAll(column: 'farmer_id', equals: farmerId, orderBy: 'sold_on');

  Future<List<BagsakanSale>> forBagsakan(String bagsakanId) =>
      fetchAll(column: 'bagsakan_id', equals: bagsakanId, orderBy: 'sold_on');

  /// Records a sale on the server. [quantities] maps crop id to kilograms.
  ///
  /// Throws [SaleRejected] when the database refuses the quantities (it
  /// re-checks them against the stock at that moment) or does not have
  /// migration 010 yet, and [ServerUnconfirmedException] when the server could
  /// not be reached. Nothing is written locally unless the server confirmed it:
  /// a sale that only exists on one phone would let the same kilograms be sold
  /// again at the next bagsakan.
  Future<List<BagsakanSale>> recordLive({
    required String saleGroupId,
    required String farmerId,
    required String bagsakanId,
    required DateTime soldOn,
    required Map<String, SaleLine> quantities,
    String? recordedBy,
  }) =>
      _callRpc(_rpc, {
        'p_farmer_id': farmerId,
        'p_bagsakan_id': bagsakanId,
        'p_sold_on': dateOnlyToWire(soldOn),
        'p_items': [
          for (final e in quantities.entries)
            {
              'crop_id': e.key,
              'quantity_kg': e.value.kg,
              'price_per_kg': e.value.pricePerKg,
            },
        ],
        'p_recorded_by': recordedBy,
        'p_sale_group_id': saleGroupId,
      });

  /// Records a harvest and its sales on the server in one transaction
  /// (`record_harvest`, migration 011). [lines] is the JSON the function reads;
  /// see [HarvestSubmission.toRpcLines]. Errors are as for [recordLive].
  Future<List<BagsakanSale>> recordHarvestLive({
    required String saleGroupId,
    required String farmerId,
    required DateTime harvestDate,
    required List<Map<String, dynamic>> lines,
    String? notes,
    String? recordedBy,
  }) =>
      _callRpc('record_harvest', {
        'p_farmer_id': farmerId,
        'p_harvest_date': dateOnlyToWire(harvestDate),
        'p_lines': lines,
        'p_notes': notes,
        'p_recorded_by': recordedBy,
        'p_sale_group_id': saleGroupId,
      });

  Future<List<BagsakanSale>> _callRpc(
      String function, Map<String, dynamic> params) async {
    final List<dynamic> data;
    try {
      final result = await client!.rpc(function, params: params);
      data = result is List ? result : (result == null ? const [] : [result]);
    } on PostgrestException catch (e) {
      // P0001: the function's own refusal, already worded for the farmer.
      if (e.code == 'P0001') throw SaleRejected(e.message);
      // The function or table is not on the server: a migration is pending.
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42P01' ||
          e.code == 'PGRST205' || e.code == '42703') {
        throw const SaleRejected(
            'The database is missing the harvest sales update. Apply '
            'supabase/migrations/010_bagsakan_sales.sql and '
            'supabase/migrations/011_harvest_sales.sql, then try again.');
      }
      throw RepositoryWriteException(table: table, cause: e);
    } on Object catch (e) {
      throw ServerUnconfirmedException(e);
    }
    final rows = data
        .map((e) => BagsakanSale.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
    await storeLocally(rows);
    return rows;
  }

  /// Adds [rows] to the device store, replacing any with the same id.
  Future<void> storeLocally(List<BagsakanSale> rows) async {
    final ids = {for (final r in rows) r.id};
    final kept = store.all().where((s) => !ids.contains(s.id)).toList()
      ..addAll(rows);
    await store.replaceAll(kept);
  }
}

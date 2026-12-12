import '../core/cache/local_cache.dart';
import '../models/bagsakan.dart';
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

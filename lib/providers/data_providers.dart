import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/logic/crop_calendar_engine.dart';
import '../core/logic/harvest_sync_engine.dart';
import '../core/logic/recommendation_engine.dart';
import '../core/logic/registry_audit.dart';
import '../core/logic/saturation_engine.dart';
import '../core/logic/suitability_engine.dart';
import '../models/bagsakan.dart';
import '../models/barangay_assignment.dart';
import '../models/calamity_report.dart';
import '../models/cooperative.dart';
import '../models/crop_declaration.dart';
import '../models/demand_signal.dart';
import '../models/enums.dart';
import '../models/expense.dart';
import '../models/farm.dart';
import '../models/logbook_entry.dart';
import '../models/planned_activity.dart';
import '../models/production_report.dart';
import '../models/profile.dart';
import 'auth_controller.dart';
import 'core_providers.dart';

// ── Farmer-scoped reads ──────────────────────────────────────────────────────

/// Farms owned by the signed-in farmer.
final farmsProvider = FutureProvider.autoDispose<List<Farm>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(farmRepositoryProvider).forOwner(profile.id);
});

/// The farmer's primary farm (first one), if any.
final primaryFarmProvider = FutureProvider.autoDispose<Farm?>((ref) async {
  final farms = await ref.watch(farmsProvider.future);
  return farms.isEmpty ? null : farms.first;
});

/// Crop declarations owned by the signed-in farmer.
final declarationsProvider =
    FutureProvider.autoDispose<List<CropDeclaration>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(declarationRepositoryProvider).forFarmer(profile.id);
});

/// All declarations across farmers — the municipal dataset feeding saturation,
/// harvest synchronization, and the cooperative supply dashboard.
final allDeclarationsProvider =
    FutureProvider.autoDispose<List<CropDeclaration>>((ref) async {
  return ref.watch(declarationRepositoryProvider).all();
});

/// Hectares already committed to active declarations on a given farm.
///
/// The declaration form validates against this: a farmer with 1.5 ha cannot
/// declare 50 ha, which the app previously allowed without complaint.
final committedAreaProvider =
    FutureProvider.autoDispose.family<double, String>((ref, farmId) async {
  // Scoped by farm, not by whoever is signed in: a technician recording a
  // planting for a farmer must see that farmer's committed land, not their own.
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return declarations
      .where((d) => d.farmId == farmId && d.status.isActive)
      .fold<double>(0, (sum, d) => sum + d.areaHa);
});

/// Expenses for a specific declaration.
final expensesForDeclarationProvider = FutureProvider.autoDispose
    .family<List<Expense>, String>((ref, declarationId) async {
  return ref.watch(expenseRepositoryProvider).forDeclaration(declarationId);
});

/// All expenses logged by the signed-in farmer.
final farmerExpensesProvider =
    FutureProvider.autoDispose<List<Expense>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(expenseRepositoryProvider).forFarmer(profile.id);
});

/// The farmer's agronomic logbook.
final logbookProvider =
    FutureProvider.autoDispose<List<LogbookEntry>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(logbookRepositoryProvider).forFarmer(profile.id);
});

/// One logbook entry with the farmer and crop it belongs to. Either is null
/// when the record it points at is missing, and is then shown as missing.
typedef FarmLogRow = ({
  LogbookEntry entry,
  Profile? farmer,
  CropDeclaration? declaration,
});

/// Logbook entries, latest first, for the MAO and cooperative portals: one
/// farmer's whole logbook, or for null, the latest entries of all farmers. They
/// are the same `logbook_entries` rows the farmers see.
final farmLogProvider = FutureProvider.autoDispose
    .family<List<FarmLogRow>, String?>((ref, farmerId) async {
  final logbook = ref.watch(logbookRepositoryProvider);
  final (entries, farmers, declarations) = await (
    farmerId == null ? logbook.recent() : logbook.forFarmer(farmerId),
    ref.watch(allFarmersProvider.future),
    ref.watch(allDeclarationsProvider.future),
  ).wait;
  final farmerById = {for (final f in farmers) f.id: f};
  final declarationById = {for (final d in declarations) d.id: d};
  return [
    for (final e in entries)
      (
        entry: e,
        farmer: farmerById[e.farmerId],
        declaration: declarationById[e.declarationId],
      ),
  ];
});

/// The farmer's calamity / incident reports.
final calamityProvider =
    FutureProvider.autoDispose<List<CalamityReport>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(calamityRepositoryProvider).forFarmer(profile.id);
});

/// The farmer's post-harvest production reports.
final productionReportsProvider =
    FutureProvider.autoDispose<List<ProductionReport>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(productionRepositoryProvider).forFarmer(profile.id);
});

/// A production report for a specific declaration (null until harvested).
final productionForDeclarationProvider = FutureProvider.autoDispose
    .family<ProductionReport?, String>((ref, declarationId) async {
  return ref.watch(productionRepositoryProvider).forDeclaration(declarationId);
});

/// All post-harvest production reports across the municipality — used to track
/// actual deliveries per bagsakan and infer each farmer's expected next-cycle
/// drop-off point.
final allProductionReportsProvider =
    FutureProvider.autoDispose<List<ProductionReport>>((ref) async {
  return ref.watch(productionRepositoryProvider).all();
});

/// All registered Bagsakan (trading post) hubs.
final bagsakansProvider =
    FutureProvider.autoDispose<List<Bagsakan>>((ref) async {
  return ref.watch(bagsakanRepositoryProvider).all();
});

/// All registered farmer accounts (for Technician / MAO field portal).
final allFarmersProvider =
    FutureProvider.autoDispose<List<Profile>>((ref) async {
  return ref.watch(authRepositoryProvider).fetchFarmers();
});

/// Technician, MAO, and BAW accounts — resolves "recorded by" / "verified by"
/// ids to people.
final allStaffProvider = FutureProvider.autoDispose<List<Profile>>((ref) async {
  return ref.watch(authRepositoryProvider).fetchStaff();
});

/// Registry totals and integrity checks — the **one** computation behind the
/// Technician dashboard and the MAO/Admin overview, so both portals report
/// identical figures from identical records.
final registrySummaryProvider =
    FutureProvider.autoDispose<RegistrySummary>((ref) async {
  final results = await Future.wait([
    ref.watch(allFarmersProvider.future),
    ref.watch(allStaffProvider.future),
  ]);
  return RegistryAudit.summarize(
    farmers: results[0],
    staff: results[1],
    farms: await ref.watch(allFarmsProvider.future),
    declarations: await ref.watch(allDeclarationsProvider.future),
    reports: await ref.watch(allProductionReportsProvider.future),
    bagsakans: await ref.watch(bagsakansProvider.future),
    // The highest yield per hectare the bundled crop dataset records — the
    // same calibration the declaration form derives expected yield from.
    yieldCeilingKgPerHa: {
      for (final e in ref.watch(calibrationProvider).entries)
        e.key: e.value.maxYieldKgPerHa,
    },
  );
});

/// All farms across farmers (for Technician / MAO field portal).
final allFarmsProvider = FutureProvider.autoDispose<List<Farm>>((ref) async {
  return ref.watch(farmRepositoryProvider).all();
});

/// Farms owned by a specific farmer ID (used when a technician encodes on
/// behalf of a farmer).
final farmsForFarmerProvider = FutureProvider.autoDispose
    .family<List<Farm>, String>((ref, farmerId) async {
  return ref.watch(farmRepositoryProvider).forOwner(farmerId);
});

/// Crop declarations for a specific farmer ID.
final declarationsForFarmerProvider = FutureProvider.autoDispose
    .family<List<CropDeclaration>, String>((ref, farmerId) async {
  return ref.watch(declarationRepositoryProvider).forFarmer(farmerId);
});

/// Production reports for a specific farmer ID.
final productionForFarmerProvider = FutureProvider.autoDispose
    .family<List<ProductionReport>, String>((ref, farmerId) async {
  return ref.watch(productionRepositoryProvider).forFarmer(farmerId);
});

/// Resolves the expected Bagsakan ID for a farmer's next cropping period based
/// on where they delivered in their previous harvest (or interview record).
/// Null when nothing on record says where the farmer delivers.
final expectedBagsakanForFarmerProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, farmerId) async {
  final info =
      await ref.watch(expectedBagsakanInfoForFarmerProvider(farmerId).future);
  return info?.bagsakanId;
});

/// The farmer's expected bagsakan together with the record it came from.
final expectedBagsakanInfoForFarmerProvider = FutureProvider.autoDispose
    .family<ExpectedBagsakan?, String>((ref, farmerId) async {
  final bagsakans = await ref.watch(bagsakansProvider.future);
  final reports = await ref.watch(productionForFarmerProvider(farmerId).future);
  final declarations =
      await ref.watch(declarationsForFarmerProvider(farmerId).future);
  final current = ref.watch(farmerContextProvider);
  Profile? profile = current?.id == farmerId ? current : null;
  if (profile == null) {
    final farmers = await ref.watch(allFarmersProvider.future);
    for (final f in farmers) {
      if (f.id == farmerId) {
        profile = f;
        break;
      }
    }
  }
  return SaturationEngine.expectedBagsakanForFarmer(
    farmerId: farmerId,
    bagsakans: bagsakans,
    reports: reports,
    declarations: declarations,
    profile: profile,
  );
});

/// Per-bagsakan supply vs. demand and recorded delivery summaries.
final bagsakanSaturationProvider =
    FutureProvider.autoDispose<List<BagsakanSaturationSummary>>((ref) async {
  final bagsakans = await ref.watch(bagsakansProvider.future);
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final reports = await ref.watch(allProductionReportsProvider.future);
  final farmers = await ref.watch(allFarmersProvider.future);
  final window = ref.watch(saturationWindowProvider);
  return SaturationEngine.forBagsakans(
    bagsakans: bagsakans,
    declarations: declarations,
    reports: reports,
    profilesById: {for (final f in farmers) f.id: f},
    window: window,
  );
});

/// Active plantings harvesting in the same window that no record places at a
/// registered bagsakan — supply counted at none of the bagsakans, listed so
/// the bagsakan totals can say what they leave out.
final unroutedSupplyProvider =
    FutureProvider.autoDispose<List<CropDeclaration>>((ref) async {
  final bagsakans = await ref.watch(bagsakansProvider.future);
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final reports = await ref.watch(allProductionReportsProvider.future);
  final farmers = await ref.watch(allFarmersProvider.future);
  return SaturationEngine.unroutedSupply(
    bagsakans: bagsakans,
    declarations: declarations,
    reports: reports,
    profilesById: {for (final f in farmers) f.id: f},
    window: ref.watch(saturationWindowProvider),
  );
});

// ── Crop calendar (scheduled agronomic operations) ───────────────────────────

/// Every scheduled operation for the signed-in farmer, across declarations.
final plannedActivitiesProvider =
    FutureProvider.autoDispose<List<PlannedActivity>>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  if (profile == null) return const [];
  return ref.watch(plannedActivityRepositoryProvider).forFarmer(profile.id);
});

/// Scheduled operations for one declaration.
final plannedForDeclarationProvider = FutureProvider.autoDispose
    .family<List<PlannedActivity>, String>((ref, declarationId) async {
  return ref
      .watch(plannedActivityRepositoryProvider)
      .forDeclaration(declarationId);
});

/// Operations due today or already overdue — the farmer's "do this now" list.
final dueActivitiesProvider =
    FutureProvider.autoDispose<List<PlannedActivity>>((ref) async {
  final all = await ref.watch(plannedActivitiesProvider.future);
  return CropCalendarEngine.dueBy(all, DateTime.now());
});

/// Operations scheduled in the next [7] days, excluding those already due.
final upcomingActivitiesProvider =
    FutureProvider.autoDispose<List<PlannedActivity>>((ref) async {
  final all = await ref.watch(plannedActivitiesProvider.future);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final horizon = today.add(const Duration(days: 7));
  return all
      .where((a) =>
          a.isPending &&
          a.scheduledOn.isAfter(today) &&
          !a.scheduledOn.isAfter(horizon))
      .toList()
    ..sort((a, b) => a.scheduledOn.compareTo(b.scheduledOn));
});

// ── Cooperative-scoped reads ─────────────────────────────────────────────────

/// The cooperative the signed-in user belongs to / administers.
final cooperativeProvider =
    FutureProvider.autoDispose<Cooperative?>((ref) async {
  final profile = ref.watch(farmerContextProvider);
  final coopId = profile?.cooperativeId;
  if (coopId == null) return null;
  return ref.watch(cooperativeRepositoryProvider).byId(coopId);
});

/// Every cooperative on record, by name — the choices offered when an account
/// records which cooperative it belongs to. Membership is always an explicit
/// choice; no account is attached to a cooperative by default.
final allCooperativesProvider =
    FutureProvider.autoDispose<List<Cooperative>>((ref) async {
  final coops = await ref.watch(cooperativeRepositoryProvider).fetchAll();
  return [...coops]..sort((a, b) => a.name.compareTo(b.name));
});

/// Buy-back programs / alternative market channels for the cooperative.
final marketChannelsProvider =
    FutureProvider.autoDispose<List<MarketChannel>>((ref) async {
  final profile = ref.watch(currentProfileProvider);
  final coopId = profile?.cooperativeId;
  if (coopId == null) return const [];
  return ref.watch(marketChannelRepositoryProvider).forCooperative(coopId);
});

/// Demand this cooperative has declared.
final myDemandSignalsProvider =
    FutureProvider.autoDispose<List<DemandSignal>>((ref) async {
  final profile = ref.watch(currentProfileProvider);
  final coopId = profile?.cooperativeId;
  if (coopId == null) return const [];
  return ref.watch(demandSignalRepositoryProvider).forCooperative(coopId);
});

/// Demand declared by every cooperative — the municipal demand picture that
/// feeds the saturation denominator.
final allDemandSignalsProvider =
    FutureProvider.autoDispose<List<DemandSignal>>((ref) async {
  return ref.watch(demandSignalRepositoryProvider).all();
});

/// The technician or BAW assigned to a barangay, surfaced on the farmer's
/// dashboard as an advisory contact.
final assignedTechnicianProvider = FutureProvider.autoDispose
    .family<BarangayAssignment?, String>((ref, barangay) async {
  final list =
      await ref.watch(barangayAssignmentRepositoryProvider).forBarangay(barangay);
  if (list.isEmpty) return null;
  // Prefer a technician over a barangay agricultural worker when both exist.
  return list.firstWhere(
    (a) => a.role == UserRole.technician,
    orElse: () => list.first,
  );
});

/// The technician assigned to the signed-in farmer's barangay.
final myTechnicianProvider =
    FutureProvider.autoDispose<BarangayAssignment?>((ref) async {
  final barangay = ref.watch(farmerContextProvider)?.barangay;
  if (barangay == null) return null;
  return ref.watch(assignedTechnicianProvider(barangay).future);
});

// ── Demand resolution ────────────────────────────────────────────────────────

/// The forward period the Saturation Index covers.
///
/// Supply and demand are both measured across this span. Exposed as a provider
/// so every screen divides like for like — a headline index computed over a
/// different horizon from the table beneath it would silently disagree.
final saturationWindowProvider = Provider<SaturationWindow>(
  (ref) => SaturationWindow.next(SaturationEngine.defaultWindowDays),
);

/// Crop id → the demand figure the Saturation Index divides by, resolved in
/// precedence order:
///   1. demand cooperatives have actually declared for the current period
///   2. the municipal monthly baseline for the current month
///   3. the bundled catalog constant
///
/// Carrying the source through means the UI can say *whose* demand this is,
/// rather than presenting an unattributable number.
final demandFiguresProvider =
    FutureProvider.autoDispose<Map<String, DemandFigure>>((ref) async {
  final calibration = ref.watch(calibrationProvider);
  final signals = await ref.watch(allDemandSignalsProvider.future);
  final window = ref.watch(saturationWindowProvider);

  // A cooperative's commitment counts only for the days it actually overlaps
  // the window, pro-rated — a 12-month contract is not 12 months of demand
  // inside a 90-day horizon.
  final declared = <String, double>{};
  final contributors = <String, Set<String>>{};
  for (final s in signals) {
    final overlap = window.overlapDays(s.periodStart, s.periodEnd);
    if (overlap <= 0) continue;
    final share = s.demandTons * overlap / s.durationDays;
    declared[s.cropId] = (declared[s.cropId] ?? 0) + share;
    contributors.putIfAbsent(s.cropId, () => {}).add(s.cooperativeId);
  }

  final figures = <String, DemandFigure>{};
  final cropIds = <String>{
    ...CropCatalog.crops.map((c) => c.id),
    ...calibration.keys,
    ...declared.keys,
  };

  for (final cropId in cropIds) {
    final cal = calibration[cropId];
    final baseline = cal != null
        ? cal.demandBetween(window.start, window.end)
        : CropCatalog.byIdOrFirst(cropId).projectedDemandTons *
            window.days /
            365;
    final baselineSource =
        cal != null ? DemandSource.baseline : DemandSource.catalog;
    final coop = declared[cropId] ?? 0;

    // A cooperative states *its own* absorption, which is a subset of the
    // market — the municipal baseline already covers bagsakan throughput to
    // the wider region. So a commitment can only raise the denominator, never
    // shrink it: one association declaring 25 t does not mean the municipality
    // only wants 25 t.
    if (coop > baseline) {
      figures[cropId] = DemandFigure(
        tons: coop,
        source: DemandSource.cooperative,
        contributorCount: contributors[cropId]?.length ?? 0,
      );
    } else {
      figures[cropId] = DemandFigure(
        tons: baseline,
        source: baselineSource,
      );
    }
  }
  return figures;
});

// ── Derived analytics ────────────────────────────────────────────────────────

/// Market Saturation Index for every crop, sorted by risk (descending).
final saturationProvider =
    FutureProvider.autoDispose<List<SaturationResult>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final demand = await ref.watch(demandFiguresProvider.future);
  return SaturationEngine.forAllCrops(
    declarations,
    demandOverrides: demand,
    window: ref.watch(saturationWindowProvider),
  );
});

/// Crop × month saturation grid over the next 12 months — the heat map.
final saturationMatrixProvider =
    FutureProvider.autoDispose<SaturationMatrix>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final calibration = ref.watch(calibrationProvider);
  return SaturationEngine.monthlyMatrix(
    declarations: declarations,
    monthlyDemand: (cropId, month) =>
        calibration[cropId]?.demandForMonth(month) ??
        CropCatalog.byIdOrFirst(cropId).projectedDemandTons / 12,
  );
});

/// Expected supply per barangay per crop — where planting is concentrated.
final supplyByBarangayProvider =
    FutureProvider.autoDispose<Map<String, Map<String, double>>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return SaturationEngine.supplyByBarangay(declarations);
});

/// Harvest peaks (crop × ISO week) across the municipality.
final harvestPeaksProvider =
    FutureProvider.autoDispose<List<HarvestPeak>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return HarvestSyncEngine.peaks(declarations);
});

/// Staggering suggestions for congested harvest windows.
final harvestSuggestionsProvider =
    FutureProvider.autoDispose<List<SyncSuggestion>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return HarvestSyncEngine.suggestions(declarations);
});

/// Ranked single-crop recommendations for the signed-in farmer's barangay.
final recommendationsProvider =
    FutureProvider.autoDispose<List<CropRecommendation>>((ref) async {
  final farm = await ref.watch(primaryFarmProvider.future);
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final demand = await ref.watch(demandFiguresProvider.future);
  final profile = ref.watch(farmerContextProvider);
  return RecommendationEngine.recommend(
    farm: farm,
    allDeclarations: declarations,
    season: Season.forMonth(DateTime.now().month),
    barangay: farm?.barangay ?? profile?.barangay,
    demandOverrides: demand,
    calibration: ref.watch(calibrationProvider),
    agronomy: ref.watch(agronomyDatasetProvider),
    window: ref.watch(saturationWindowProvider),
  );
});

/// Recommendations for an arbitrary barangay — used by the suitability screen
/// and the post-signup advisory, neither of which requires a farm record.
final recommendationsForBarangayProvider = FutureProvider.autoDispose
    .family<List<CropRecommendation>, String>((ref, barangay) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final demand = await ref.watch(demandFiguresProvider.future);
  return RecommendationEngine.recommend(
    farm: null,
    allDeclarations: declarations,
    season: Season.forMonth(DateTime.now().month),
    barangay: barangay,
    demandOverrides: demand,
    calibration: ref.watch(calibrationProvider),
    agronomy: ref.watch(agronomyDatasetProvider),
    window: ref.watch(saturationWindowProvider),
  );
});

/// Intercropping (mix-and-match) recommendations derived from the ranked list.
final intercropProvider =
    FutureProvider.autoDispose<List<IntercropRecommendation>>((ref) async {
  final ranked = await ref.watch(recommendationsProvider.future);
  return RecommendationEngine.intercrops(ranked);
});

// ── Land suitability ─────────────────────────────────────────────────────────

/// Every crop ranked by how well it grows in a barangay.
final suitabilityForBarangayProvider = Provider.autoDispose
    .family<List<SuitabilityResult>, String>((ref, barangay) {
  return SuitabilityEngine.rankCropsForBarangay(
    barangay: barangay,
    agronomy: ref.watch(agronomyDatasetProvider),
  );
});

/// The crop × barangay suitability grid, with the farmer's barangay pinned to
/// the top when known.
final suitabilityMatrixProvider =
    Provider.autoDispose<SuitabilityMatrix>((ref) {
  final barangay = ref.watch(farmerContextProvider)?.barangay;
  return SuitabilityEngine.matrix(
    agronomy: ref.watch(agronomyDatasetProvider),
    focusBarangay: barangay,
  );
});

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/logic/available_yield.dart';
import '../core/logic/bagsakan_deliveries.dart';
import '../core/logic/calamity_review.dart';
import '../core/logic/crop_calendar_engine.dart';
import '../core/logic/harvest_sync_engine.dart';
import '../core/logic/recommendation_engine.dart';
import '../core/logic/record_scope.dart';
import '../core/logic/registry_audit.dart';
import '../core/logic/saturation_engine.dart';
import '../core/logic/suitability_engine.dart';
import '../models/bagsakan.dart';
import '../models/bagsakan_sale.dart';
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

/// Every calamity report across the municipality, newest first — the queue the
/// technician, BAW and MAO review.
final allCalamitiesProvider =
    FutureProvider.autoDispose<List<CalamityReport>>((ref) async {
  final all = await ref.watch(calamityRepositoryProvider).all();
  return [...all]..sort((a, b) =>
      (b.createdAt ?? b.occurredOn).compareTo(a.createdAt ?? a.occurredOn));
});

/// Reports still waiting on a decision (submitted or under review).
final openCalamityCountProvider = Provider.autoDispose<int>((ref) {
  final all = ref.watch(allCalamitiesProvider).valueOrNull ?? const [];
  return all.where(CalamityReview.isOpen).length;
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

/// Every record a drill-down resolves names and links from, read together so
/// a breakdown screen is either fully loaded, still loading, or failed —
/// never half-filled with records that have not arrived yet.
class RecordsSnapshot {
  RecordsSnapshot({
    required this.farmers,
    required this.staff,
    required this.farms,
    required this.declarations,
    required this.reports,
    required this.bagsakans,
  })  : farmerById = {for (final f in farmers) f.id: f},
        staffById = {for (final s in staff) s.id: s},
        farmById = {for (final f in farms) f.id: f},
        declarationById = {for (final d in declarations) d.id: d},
        bagsakanById = {for (final b in bagsakans) b.id: b};

  final List<Profile> farmers;
  final List<Profile> staff;
  final List<Farm> farms;
  final List<CropDeclaration> declarations;
  final List<ProductionReport> reports;
  final List<Bagsakan> bagsakans;

  final Map<String, Profile> farmerById;
  final Map<String, Profile> staffById;
  final Map<String, Farm> farmById;
  final Map<String, CropDeclaration> declarationById;
  final Map<String, Bagsakan> bagsakanById;
}

final recordsSnapshotProvider =
    FutureProvider.autoDispose<RecordsSnapshot>((ref) async {
  final (farmers, staff, farms, declarations, reports, bagsakans) = await (
    ref.watch(allFarmersProvider.future),
    ref.watch(allStaffProvider.future),
    ref.watch(allFarmsProvider.future),
    ref.watch(allDeclarationsProvider.future),
    ref.watch(allProductionReportsProvider.future),
    ref.watch(bagsakansProvider.future),
  ).wait;
  return RecordsSnapshot(
    farmers: farmers,
    staff: staff,
    farms: farms,
    declarations: declarations,
    reports: reports,
    bagsakans: bagsakans,
  );
});

/// The signed-in cooperative's member farmers: farmer accounts whose
/// `cooperative_id` is this cooperative. Counted from the accounts, not from
/// the `member_count` typed on the cooperative's record.
final cooperativeMembersProvider =
    FutureProvider.autoDispose<CooperativeMembers?>((ref) async {
  final coop = await ref.watch(cooperativeProvider.future);
  if (coop == null) return null;
  final farmers = await ref.watch(allFarmersProvider.future);
  final scope =
      FarmerScope(cooperativeId: coop.id, cooperativeName: coop.name);
  return CooperativeMembers(
    cooperative: coop,
    scope: scope,
    members: scope.select(farmers),
  );
});

/// A cooperative and the member accounts on record.
class CooperativeMembers {
  const CooperativeMembers({
    required this.cooperative,
    required this.scope,
    required this.members,
  });

  final Cooperative cooperative;
  final FarmerScope scope;
  final List<Profile> members;

  Set<String> get memberIds => {for (final m in members) m.id};

  /// "members of Tubungan Vegetable Growers Association".
  String get groupLabel => 'members of ${cooperative.name}';

  /// The member count typed on the cooperative's record, when it disagrees
  /// with the member accounts on record; null when they agree.
  int? get recordedCountMismatch =>
      cooperative.memberCount == members.length ? null : cooperative.memberCount;
}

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

/// Everything a farmer has sold at bagsakans, every bagsakan included.
final bagsakanSalesForFarmerProvider = FutureProvider.autoDispose
    .family<List<BagsakanSale>, String>((ref, farmerId) async {
  return ref.watch(bagsakanSaleRepositoryProvider).forFarmer(farmerId);
});

/// Every sale recorded municipality-wide: what each bagsakan received and at
/// what price.
final allBagsakanSalesProvider =
    FutureProvider.autoDispose<List<BagsakanSale>>((ref) async {
  return ref.watch(bagsakanSaleRepositoryProvider).all();
});

/// Sales recorded from one planting's harvest.
final salesForDeclarationProvider = FutureProvider.autoDispose
    .family<List<BagsakanSale>, String>((ref, declarationId) async {
  return ref
      .watch(bagsakanSaleRepositoryProvider)
      .forDeclaration(declarationId);
});

/// Harvest reports as deliveries to bagsakans: one per bagsakan a harvest was
/// sold at, from its sales (see [bagsakanDeliveries]). Feeds every per-bagsakan
/// supply-versus-demand figure, so each sale updates the bagsakan it was made
/// at.
final bagsakanDeliveriesProvider =
    FutureProvider.autoDispose<List<ProductionReport>>((ref) async {
  final reports = await ref.watch(allProductionReportsProvider.future);
  final sales = await ref.watch(allBagsakanSalesProvider.future);
  return bagsakanDeliveries(reports: reports, sales: sales);
});

/// Sales recorded at one bagsakan, newest first.
final bagsakanSalesAtProvider = FutureProvider.autoDispose
    .family<List<BagsakanSale>, String>((ref, bagsakanId) async {
  return ref.watch(bagsakanSaleRepositoryProvider).forBagsakan(bagsakanId);
});

/// What a farmer still has to sell per crop: harvested yield − loss − sold.
///
/// Every bagsakan's sale form reads this one figure, so kilograms sold at one
/// bagsakan are already gone when the next bagsakan's form opens.
final availableYieldProvider = FutureProvider.autoDispose
    .family<AvailableYield, String>((ref, farmerId) async {
  final reports = await ref.watch(productionForFarmerProvider(farmerId).future);
  final declarations =
      await ref.watch(declarationsForFarmerProvider(farmerId).future);
  final sales = await ref.watch(bagsakanSalesForFarmerProvider(farmerId).future);
  return AvailableYield.from(
    farmerId: farmerId,
    reports: reports,
    declarations: declarations,
    sales: sales,
  );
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
  final reports = await ref.watch(bagsakanDeliveriesProvider.future);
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
  final reports = await ref.watch(bagsakanDeliveriesProvider.future);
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
///
/// Only plantings still on schedule: a finished one asks for nothing, and one
/// past its harvest date is shown as an overdue harvest instead — its months
/// of unticked land preparation would bury the work that is actually due.
final dueActivitiesProvider =
    FutureProvider.autoDispose<List<PlannedActivity>>((ref) async {
  final (all, offSchedule) = await (
    ref.watch(plannedActivitiesProvider.future),
    ref.watch(_offScheduleDeclarationIdsProvider.future),
  ).wait;
  return CropCalendarEngine.dueBy(
    all.where((a) => !offSchedule.contains(a.declarationId)).toList(),
    DateTime.now(),
  );
});

/// Ids of the farmer's plantings known to be closed or past their harvest.
/// Work on any other planting — including one not loaded — still counts.
final _offScheduleDeclarationIdsProvider =
    FutureProvider.autoDispose<Set<String>>((ref) async {
  final declarations = await ref.watch(declarationsProvider.future);
  final now = DateTime.now();
  return {
    for (final d in declarations)
      if (d.status != DeclarationStatus.active || d.isHarvestOverdue(now))
        d.id,
  };
});

/// Operations scheduled in the next [7] days, excluding those already due.
final upcomingActivitiesProvider =
    FutureProvider.autoDispose<List<PlannedActivity>>((ref) async {
  final (all, offSchedule) = await (
    ref.watch(plannedActivitiesProvider.future),
    ref.watch(_offScheduleDeclarationIdsProvider.future),
  ).wait;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final horizon = today.add(const Duration(days: 7));
  return all
      .where((a) =>
          !offSchedule.contains(a.declarationId) &&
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

/// Crop id → the demand the Saturation Index divides by: what cooperatives
/// recorded in `demand_signals` for the window (or, where none did, what the
/// bagsakan hubs recorded; see [DemandFigure.resolve]), each commitment pro-rated to
/// the days it overlaps the window ([DemandFigure.fromSignals]).
///
/// Only recorded demand counts. A crop nobody recorded demand for gets
/// [DemandFigure.none] and is shown as *not rated* — the synthetic planning
/// baseline and the catalog constant are never put in its place.
final demandFiguresProvider =
    FutureProvider.autoDispose<Map<String, DemandFigure>>((ref) async {
  final signals = await ref.watch(allDemandSignalsProvider.future);
  final bagsakans = await ref.watch(bagsakansProvider.future);
  final window = ref.watch(saturationWindowProvider);
  final cropIds = <String>{
    ...CropCatalog.crops.map((c) => c.id),
    ...signals.map((s) => s.cropId),
    ...bagsakans.expand((b) => b.cropDemandTons.keys),
  };
  return {
    for (final cropId in cropIds)
      cropId: DemandFigure.resolve(
          cropId: cropId,
          signals: signals,
          bagsakans: bagsakans,
          window: window),
  };
});

// ── Derived analytics ────────────────────────────────────────────────────────

/// Market Saturation Index for every crop: rated crops by risk (descending),
/// then crops with no demand on record.
final saturationProvider =
    FutureProvider.autoDispose<List<SaturationResult>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final demand = await ref.watch(demandFiguresProvider.future);
  return SaturationEngine.forAllCrops(
    declarations,
    demand: demand,
    window: ref.watch(saturationWindowProvider),
  );
});

/// The saturation result for one crop — the record behind a crop's
/// supply-vs-demand figure, for its drill-down.
final saturationForCropProvider = FutureProvider.autoDispose
    .family<SaturationResult?, String>((ref, cropId) async {
  final all = await ref.watch(saturationProvider.future);
  for (final r in all) {
    if (r.cropId == cropId) return r;
  }
  return null;
});

/// Crop × month saturation grid over the next 12 months — the heat map. Each
/// month is compared with the demand cooperatives recorded for that month.
final saturationMatrixProvider =
    FutureProvider.autoDispose<SaturationMatrix>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final signals = await ref.watch(allDemandSignalsProvider.future);
  final bagsakans = await ref.watch(bagsakansProvider.future);
  return SaturationEngine.monthlyMatrix(
    declarations: declarations,
    demandFor: (cropId, month) => DemandFigure.resolve(
        cropId: cropId, signals: signals, bagsakans: bagsakans, window: month),
  );
});

/// Expected supply per barangay per crop — where planting is concentrated.
final supplyByBarangayProvider =
    FutureProvider.autoDispose<Map<String, Map<String, double>>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  return SaturationEngine.supplyByBarangay(declarations);
});

/// Recorded demand for a crop over one week, resolved exactly as the
/// saturation ratings resolve it ([DemandFigure.resolve]), so a harvest week
/// is judged against the same demand records.
final weeklyDemandProvider =
    FutureProvider.autoDispose<WeeklyDemand>((ref) async {
  final signals = await ref.watch(allDemandSignalsProvider.future);
  final bagsakans = await ref.watch(bagsakansProvider.future);
  return (cropId, week) => DemandFigure.resolve(
      cropId: cropId, signals: signals, bagsakans: bagsakans, window: week);
});

/// Upcoming harvest peaks (crop × ISO week, from this week on) across the
/// municipality. Weeks already over are not upcoming and cannot be
/// staggered, so they are left out.
final harvestPeaksProvider =
    FutureProvider.autoDispose<List<HarvestPeak>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final weeklyDemand = await ref.watch(weeklyDemandProvider.future);
  return HarvestSyncEngine.peaks(declarations,
      from: DateTime.now(), demandForWeek: weeklyDemand);
});

/// Staggering suggestions for congested harvest windows.
final harvestSuggestionsProvider =
    FutureProvider.autoDispose<List<SyncSuggestion>>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final weeklyDemand = await ref.watch(weeklyDemandProvider.future);
  return HarvestSyncEngine.suggestions(declarations,
      demandForWeek: weeklyDemand);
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
    demand: demand,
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
    demand: demand,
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

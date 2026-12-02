import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../constants/app_constants.dart';

/// The forward period a Saturation Index covers.
///
/// Supply and demand must be measured over the *same* span or the ratio is
/// meaningless — summing every standing declaration against one month of demand
/// makes every crop look catastrophically oversupplied. The default is one
/// cropping cycle, which is the horizon a planting decision actually affects.
class SaturationWindow {
  const SaturationWindow(this.start, this.end);

  /// A window of [days] starting today (or from [from]).
  factory SaturationWindow.next(int days, {DateTime? from}) {
    final now = from ?? DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    return SaturationWindow(start, start.add(Duration(days: days)));
  }

  final DateTime start;
  final DateTime end;

  int get days => end.difference(start).inDays;

  bool contains(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  /// Days this window shares with `[otherStart, otherEnd]` — used to pro-rate a
  /// cooperative's commitment that only partly overlaps the window.
  int overlapDays(DateTime otherStart, DateTime otherEnd) {
    final from = otherStart.isAfter(start) ? otherStart : start;
    final to = otherEnd.isBefore(end) ? otherEnd : end;
    final overlap = to.difference(from).inDays;
    return overlap < 0 ? 0 : overlap;
  }
}

/// A demand figure plus where it came from, so the Saturation Index can say
/// what it divided by rather than presenting an anonymous number.
class DemandFigure {
  const DemandFigure({
    required this.tons,
    required this.source,
    this.contributorCount = 0,
  });

  final double tons;
  final DemandSource source;

  /// How many cooperatives declared this demand ([DemandSource.cooperative]).
  final int contributorCount;

  static const DemandFigure none =
      DemandFigure(tons: 0, source: DemandSource.catalog);

  String get provenance => switch (source) {
        DemandSource.cooperative =>
          'declared by $contributorCount cooperative(s)',
        DemandSource.baseline => 'municipal monthly baseline',
        DemandSource.catalog => 'catalog fallback',
      };
}

/// Result of a Market Saturation Index computation for one crop.
///
/// Compares **expected supply** (the sum of active declarations' projected
/// yields) against **market demand**, and bands the ratio into low / moderate /
/// high oversupply risk.
class SaturationResult {
  const SaturationResult({
    required this.cropId,
    required this.expectedSupplyTons,
    required this.demand,
    required this.index,
    required this.level,
    required this.contributingDeclarations,
    required this.window,
  });

  final String cropId;

  /// Tons expected to be harvested **within [window]** — not every standing
  /// declaration, which would be a different unit from the demand it divides.
  final double expectedSupplyTons;
  final DemandFigure demand;

  /// Saturation Index = expected supply ÷ market demand, over [window].
  final double index;
  final SaturationLevel level;
  final int contributingDeclarations;

  /// The forward period both sides of the ratio describe.
  final SaturationWindow window;

  String get cropName => CropCatalog.nameFor(cropId);

  double get demandTons => demand.tons;
  DemandSource get demandSource => demand.source;

  /// Surplus above demand, in tons (0 when supply ≤ demand).
  double get surplusTons =>
      (expectedSupplyTons - demandTons).clamp(0, double.infinity);

  double get demandFillRatio => demandTons <= 0 ? 0 : index;
}

/// One cell of the crop × month saturation heat map.
class SaturationCell {
  const SaturationCell({
    required this.cropId,
    required this.month,
    required this.year,
    required this.supplyTons,
    required this.demandTons,
    required this.index,
    required this.level,
  });

  final String cropId;
  final int month;
  final int year;
  final double supplyTons;
  final double demandTons;
  final double index;
  final SaturationLevel level;
}

/// A crop × month saturation grid over a rolling horizon.
class SaturationMatrix {
  const SaturationMatrix({
    required this.cropIds,
    required this.months,
    required this.cells,
  });

  final List<String> cropIds;

  /// The first day of each month in the horizon, in order.
  final List<DateTime> months;

  /// crop id → month key (`yyyy-MM`) → cell.
  final Map<String, Map<String, SaturationCell>> cells;

  static String monthKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}';

  SaturationCell? at(String cropId, DateTime month) =>
      cells[cropId]?[monthKey(month)];

  bool get isEmpty => cropIds.isEmpty || months.isEmpty;
}

/// Pure functions computing the Market Saturation Index.
class SaturationEngine {
  const SaturationEngine._();

  /// Band thresholds on the supply/demand ratio.
  ///   index < 0.85           → low risk
  ///   0.85 ≤ index ≤ 1.15    → moderate risk (near balance)
  ///   index > 1.15           → high oversupply risk
  static const double lowCeiling = 0.85;
  static const double highFloor = 1.15;

  /// One cropping cycle. Supply harvesting beyond this is not competing with
  /// what is in the ground now.
  static const int defaultWindowDays = 90;

  static SaturationLevel levelForIndex(double index) {
    if (index < lowCeiling) return SaturationLevel.low;
    if (index > highFloor) return SaturationLevel.high;
    return SaturationLevel.moderate;
  }

  /// Compute saturation for a single crop over a forward [window].
  ///
  /// Only declarations **harvesting inside the window** count toward supply, so
  /// the numerator and the denominator describe the same period. [demandOverride]
  /// must already be scaled to that window, and carries its provenance —
  /// cooperative-declared where available, else the seasonal baseline.
  static SaturationResult forCrop({
    required String cropId,
    required List<CropDeclaration> declarations,
    DemandFigure? demandOverride,
    SaturationWindow? window,
  }) {
    final w = window ?? SaturationWindow.next(defaultWindowDays);
    final relevant = declarations
        .where((d) =>
            d.cropId == cropId &&
            d.status.isActive &&
            w.contains(d.expectedHarvestDate))
        .toList();
    final supply =
        relevant.fold<double>(0, (sum, d) => sum + d.expectedYieldTons);
    final demand = demandOverride ??
        DemandFigure(
          // Catalog demand is annual; pro-rate it to the window.
          tons: CropCatalog.byIdOrFirst(cropId).projectedDemandTons *
              w.days /
              365,
          source: DemandSource.catalog,
        );
    final index = demand.tons <= 0 ? 0.0 : supply / demand.tons;
    return SaturationResult(
      cropId: cropId,
      expectedSupplyTons: supply,
      demand: demand,
      index: index,
      level: levelForIndex(index),
      contributingDeclarations: relevant.length,
      window: w,
    );
  }

  /// Compute saturation for every crop in the catalog plus any extra crop
  /// present in [declarations].
  static List<SaturationResult> forAllCrops(
    List<CropDeclaration> declarations, {
    Map<String, DemandFigure>? demandOverrides,
    SaturationWindow? window,
  }) {
    final w = window ?? SaturationWindow.next(defaultWindowDays);
    final cropIds = <String>{
      ...CropCatalog.crops.map((c) => c.id),
      ...declarations.map((d) => d.cropId),
    };
    final results = cropIds
        .map((id) => forCrop(
              cropId: id,
              declarations: declarations,
              demandOverride: demandOverrides?[id],
              window: w,
            ))
        .toList()
      ..sort((a, b) => b.index.compareTo(a.index));
    return results;
  }

  /// Build a crop × month saturation grid over [months] months from [from].
  ///
  /// Supply lands in the month a declaration is expected to be harvested, and
  /// is compared against that month's demand — because the same tonnage is a
  /// glut in the harvest peak and a shortfall in the lean season.
  static SaturationMatrix monthlyMatrix({
    required List<CropDeclaration> declarations,
    required double Function(String cropId, int month) monthlyDemand,
    DateTime? from,
    int months = 12,
  }) {
    final start = from ?? DateTime.now();
    final horizon = List.generate(
      months,
      (i) => DateTime(start.year, start.month + i, 1),
    );
    final cropIds = <String>{
      ...CropCatalog.crops.map((c) => c.id),
      ...declarations.map((d) => d.cropId),
    }.toList();

    // Bucket expected supply into the month of expected harvest.
    final supply = <String, Map<String, double>>{};
    for (final d in declarations) {
      if (!d.status.isActive) continue;
      final key = SaturationMatrix.monthKey(d.expectedHarvestDate);
      supply.putIfAbsent(d.cropId, () => {});
      supply[d.cropId]![key] = (supply[d.cropId]![key] ?? 0) + d.expectedYieldTons;
    }

    final cells = <String, Map<String, SaturationCell>>{};
    for (final cropId in cropIds) {
      cells[cropId] = {};
      for (final m in horizon) {
        final key = SaturationMatrix.monthKey(m);
        final s = supply[cropId]?[key] ?? 0;
        final dem = monthlyDemand(cropId, m.month);
        final index = dem <= 0 ? 0.0 : s / dem;
        cells[cropId]![key] = SaturationCell(
          cropId: cropId,
          month: m.month,
          year: m.year,
          supplyTons: s,
          demandTons: dem,
          index: index,
          level: levelForIndex(index),
        );
      }
    }

    return SaturationMatrix(
      cropIds: cropIds,
      months: horizon,
      cells: cells,
    );
  }

  /// Expected supply in tons per crop per barangay — the concentration view
  /// showing where a crop is being planted heavily.
  static Map<String, Map<String, double>> supplyByBarangay(
    List<CropDeclaration> declarations,
  ) {
    final map = <String, Map<String, double>>{};
    for (final d in declarations) {
      if (!d.status.isActive) continue;
      map.putIfAbsent(d.barangay, () => {});
      map[d.barangay]![d.cropId] =
          (map[d.barangay]![d.cropId] ?? 0) + d.expectedYieldTons;
    }
    return map;
  }

  /// Infers where [farmerId] is expected to deliver their next harvest, and
  /// on what evidence. See [expectedBagsakanForFarmer].
  static String? expectedBagsakanIdForFarmer({
    required String farmerId,
    required List<Bagsakan> bagsakans,
    List<ProductionReport> reports = const [],
    List<CropDeclaration> declarations = const [],
    Profile? profile,
  }) =>
      expectedBagsakanForFarmer(
        farmerId: farmerId,
        bagsakans: bagsakans,
        reports: reports,
        declarations: declarations,
        profile: profile,
      )?.bagsakanId;

  /// Where [farmerId] is expected to deliver their next harvest, from the
  /// first of these that exists:
  /// 1. their most recent post-harvest [ProductionReport] (`bagsakanId` or a
  ///    `buyerName` matching a registered bagsakan),
  /// 2. the [Profile.defaultBagsakanId] recorded in a technician interview,
  /// 3. the bagsakan named on their most recent [CropDeclaration].
  ///
  /// Null when none of these is recorded. There is deliberately no "first
  /// bagsakan" fallback: assigning a farmer to a trading post nobody recorded
  /// would inflate that bagsakan's projected supply with invented volume.
  static ExpectedBagsakan? expectedBagsakanForFarmer({
    required String farmerId,
    required List<Bagsakan> bagsakans,
    List<ProductionReport> reports = const [],
    List<CropDeclaration> declarations = const [],
    Profile? profile,
  }) {
    if (bagsakans.isEmpty) return null;
    final validIds = {for (final b in bagsakans) b.id};
    final byLowerName = {
      for (final b in bagsakans) b.name.toLowerCase().trim(): b.id,
    };

    final farmerReports = reports
        .where((r) => r.farmerId == farmerId)
        .toList()
      ..sort((a, b) => b.harvestedOn.compareTo(a.harvestedOn));
    for (final r in farmerReports) {
      final id = (r.bagsakanId != null && validIds.contains(r.bagsakanId))
          ? r.bagsakanId
          : byLowerName[r.buyerName?.toLowerCase().trim()];
      if (id != null) {
        return ExpectedBagsakan(id, ExpectedBagsakanBasis.lastDelivery,
            since: r.harvestedOn);
      }
    }

    if (profile?.defaultBagsakanId != null &&
        validIds.contains(profile!.defaultBagsakanId)) {
      return ExpectedBagsakan(
          profile.defaultBagsakanId!, ExpectedBagsakanBasis.interview);
    }

    final farmerDecls = declarations
        .where((d) => d.farmerId == farmerId && d.bagsakanId != null)
        .toList()
      ..sort((a, b) => b.plantingDate.compareTo(a.plantingDate));
    for (final d in farmerDecls) {
      if (validIds.contains(d.bagsakanId)) {
        return ExpectedBagsakan(
            d.bagsakanId!, ExpectedBagsakanBasis.declaration,
            since: d.plantingDate);
      }
    }

    return null;
  }

  /// Computes per-bagsakan expected supply (from standing declarations +
  /// historical drop-off preference), recorded actual deliveries, and demand
  /// capacity across all crops.
  static List<BagsakanSaturationSummary> forBagsakans({
    required List<Bagsakan> bagsakans,
    required List<CropDeclaration> declarations,
    required List<ProductionReport> reports,
    Map<String, Profile> profilesById = const {},
    SaturationWindow? window,
  }) {
    if (bagsakans.isEmpty) return const [];
    final w = window ?? SaturationWindow.next(defaultWindowDays);
    final validIds = {for (final b in bagsakans) b.id};
    final byLowerName = {
      for (final b in bagsakans) b.name.toLowerCase().trim(): b.id,
    };

    // Map declarationId -> cropId for attributing post-harvest production reports.
    final declById = {for (final d in declarations) d.id: d};

    // Cache expected bagsakan per farmer so active declarations without an
    // explicit bagsakanId still project onto the bagsakan where that farmer
    // normally drops off produce.
    final inferredBagsakanByFarmer = <String, String?>{};
    String? resolveForDeclaration(CropDeclaration d) {
      if (d.bagsakanId != null && validIds.contains(d.bagsakanId)) {
        return d.bagsakanId;
      }
      return inferredBagsakanByFarmer.putIfAbsent(
        d.farmerId,
        () => expectedBagsakanIdForFarmer(
          farmerId: d.farmerId,
          bagsakans: bagsakans,
          reports: reports,
          declarations: declarations,
          profile: profilesById[d.farmerId],
        ),
      );
    }

    String? resolveForReport(ProductionReport r) {
      if (r.bagsakanId != null && validIds.contains(r.bagsakanId)) {
        return r.bagsakanId;
      }
      final buyer = r.buyerName?.toLowerCase().trim();
      if (buyer != null && byLowerName.containsKey(buyer)) {
        return byLowerName[buyer];
      }
      final decl = declById[r.declarationId];
      if (decl?.bagsakanId != null && validIds.contains(decl!.bagsakanId)) {
        return decl.bagsakanId;
      }
      // A sale "to a bagsakan" that names no registered bagsakan cannot be
      // placed; it is left out rather than credited to an arbitrary one.
      return null;
    }

    // "Past cycle" = the same length of time immediately before the window,
    // so delivered volume is compared like for like with the forward outlook.
    final pastStart = w.start.subtract(Duration(days: w.days));
    bool inPastCycle(DateTime d) =>
        !d.isBefore(pastStart) && d.isBefore(w.start);

    // Group active declarations inside window by (bagsakanId, cropId).
    final expectedTons = <String, Map<String, double>>{};
    final farmersPerBagsakanCrop = <String, Map<String, Set<String>>>{};
    for (final d in declarations) {
      if (!d.status.isActive || !w.contains(d.expectedHarvestDate)) continue;
      final bId = resolveForDeclaration(d);
      if (bId == null) continue;
      expectedTons.putIfAbsent(bId, () => {});
      expectedTons[bId]![d.cropId] =
          (expectedTons[bId]![d.cropId] ?? 0) + d.expectedYieldTons;
      farmersPerBagsakanCrop
          .putIfAbsent(bId, () => {})
          .putIfAbsent(d.cropId, () => {})
          .add(d.farmerId);
    }

    // Group actual delivered harvest reports by (bagsakanId, cropId).
    final deliveredTons = <String, Map<String, double>>{};
    final deliveryCount = <String, int>{};
    for (final r in reports) {
      if (!inPastCycle(r.harvestedOn)) continue;
      final bId = resolveForReport(r);
      if (bId == null) continue;
      // The crop comes from the report's declaration; a report whose
      // declaration is missing cannot be attributed to a crop, so it is
      // skipped rather than counted as the first crop in the catalog.
      final cropId = declById[r.declarationId]?.cropId;
      if (cropId == null) continue;
      deliveredTons.putIfAbsent(bId, () => {});
      deliveredTons[bId]![cropId] =
          (deliveredTons[bId]![cropId] ?? 0) + r.actualYieldTons;
      deliveryCount[bId] = (deliveryCount[bId] ?? 0) + 1;
    }

    final summaries = <BagsakanSaturationSummary>[];
    for (final b in bagsakans) {
      final byCrop = <BagsakanCropSupply>[];
      for (final crop in CropCatalog.crops) {
        final exp = expectedTons[b.id]?[crop.id] ?? 0.0;
        final deliv = deliveredTons[b.id]?[crop.id] ?? 0.0;
        // Bagsakan demand is recorded per 90-day cycle; scale to the window.
        final dem = b.demandForCropTons(crop.id) * (w.days / 90.0);
        final idx = dem <= 0 ? 0.0 : exp / dem;
        final fCount = farmersPerBagsakanCrop[b.id]?[crop.id]?.length ?? 0;
        byCrop.add(BagsakanCropSupply(
          bagsakanId: b.id,
          cropId: crop.id,
          expectedSupplyTons: exp,
          deliveredSupplyTons: deliv,
          demandTons: dem,
          index: idx,
          level: levelForIndex(idx),
          farmerCount: fCount,
          demandRecorded: b.hasRecordedDemandFor(crop.id),
        ));
      }
      byCrop.sort((a, b) => b.index.compareTo(a.index));
      summaries.add(BagsakanSaturationSummary(
        bagsakan: b,
        byCrop: byCrop,
        recordedDeliveryCount: deliveryCount[b.id] ?? 0,
        window: w,
      ));
    }
    return summaries;
  }
}

/// Supply vs. demand for one crop at a specific [Bagsakan].
class BagsakanCropSupply {
  const BagsakanCropSupply({
    required this.bagsakanId,
    required this.cropId,
    required this.expectedSupplyTons,
    required this.deliveredSupplyTons,
    required this.demandTons,
    required this.index,
    required this.level,
    required this.farmerCount,
    this.demandRecorded = true,
  });

  final String bagsakanId;
  final String cropId;

  /// Standing crop volume expected to be dropped off here in the next window.
  final double expectedSupplyTons;

  /// Harvest volume recorded as delivered (`gn bagsak`) here during the past
  /// cycle — the same number of days immediately before the window.
  final double deliveredSupplyTons;

  /// False when no technician recorded this bagsakan's demand for the crop.
  /// [demandTons] is then 0 and [index] / [level] carry no meaning: the
  /// supply-vs-demand comparison cannot be made, and the UI says so instead of
  /// estimating a figure.
  final bool demandRecorded;

  /// Recorded demand (tons) of this bagsakan for this crop over the window;
  /// 0 when not recorded (see [demandRecorded]).
  final double demandTons;

  /// Expected supply ÷ demand ratio (0 when demand is not recorded).
  final double index;

  /// Risk band. Only meaningful when [demandRecorded].
  final SaturationLevel level;
  final int farmerCount;

  String get cropName => CropCatalog.nameFor(cropId);

  /// Unfilled demand headroom (tons) before this bagsakan reaches capacity.
  double get remainingDemandTons =>
      (demandTons - expectedSupplyTons).clamp(0, double.infinity);

  /// Surplus above demand (tons).
  double get surplusTons =>
      (expectedSupplyTons - demandTons).clamp(0, double.infinity);
}

/// Aggregated supply vs. demand picture for one [Bagsakan] trading post.
class BagsakanSaturationSummary {
  const BagsakanSaturationSummary({
    required this.bagsakan,
    required this.byCrop,
    required this.recordedDeliveryCount,
    required this.window,
  });

  final Bagsakan bagsakan;
  final List<BagsakanCropSupply> byCrop;
  final int recordedDeliveryCount;
  final SaturationWindow window;

  double get totalExpectedSupplyTons =>
      byCrop.fold<double>(0, (s, c) => s + c.expectedSupplyTons);

  double get totalDeliveredTons =>
      byCrop.fold<double>(0, (s, c) => s + c.deliveredSupplyTons);

  double get totalDemandTons =>
      byCrop.fold<double>(0, (s, c) => s + c.demandTons);

  /// Expected supply of crops whose demand *is* recorded — the only supply
  /// the overall index can honestly be compared against.
  double get comparableSupplyTons => byCrop
      .where((c) => c.demandRecorded)
      .fold<double>(0, (s, c) => s + c.expectedSupplyTons);

  /// Crops with no recorded demand here (their supply cannot be assessed).
  List<BagsakanCropSupply> get cropsWithoutDemand =>
      byCrop.where((c) => !c.demandRecorded).toList();

  /// Whether any demand has been recorded for this bagsakan at all.
  bool get hasRecordedDemand => totalDemandTons > 0;

  double get overallIndex =>
      totalDemandTons <= 0 ? 0.0 : comparableSupplyTons / totalDemandTons;

  SaturationLevel get overallLevel =>
      SaturationEngine.levelForIndex(overallIndex);

  /// Crops with low projected supply relative to recorded demand — safe to
  /// plant now. A crop with no recorded demand is excluded: nothing on record
  /// says anyone at this bagsakan will buy it.
  List<BagsakanCropSupply> get lowSupplyCrops => byCrop
      .where((c) => c.demandRecorded && c.level == SaturationLevel.low)
      .toList();

  /// Crops at risk of oversupply at this bagsakan.
  List<BagsakanCropSupply> get oversuppliedCrops => byCrop
      .where((c) => c.demandRecorded && c.level == SaturationLevel.high)
      .toList();

  BagsakanCropSupply? forCrop(String cropId) {
    for (final c in byCrop) {
      if (c.cropId == cropId) return c;
    }
    return null;
  }
}

/// What a farmer's expected bagsakan was inferred from.
enum ExpectedBagsakanBasis {
  lastDelivery('Where you delivered your last harvest'),
  interview('Recorded by your technician'),
  declaration('Named on your latest crop declaration');

  const ExpectedBagsakanBasis(this.label);
  final String label;
}

/// A farmer's expected drop-off bagsakan and the evidence behind it.
class ExpectedBagsakan {
  const ExpectedBagsakan(this.bagsakanId, this.basis, {this.since});
  final String bagsakanId;
  final ExpectedBagsakanBasis basis;

  /// Date of the record it was inferred from, when there is one.
  final DateTime? since;
}

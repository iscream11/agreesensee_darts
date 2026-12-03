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

  /// Start of the "past cycle": the same number of days immediately before
  /// [start]. Recorded deliveries are compared over this span so they read
  /// like for like with the forward outlook.
  DateTime get pastCycleStart => start.subtract(Duration(days: days));

  /// Whether [d] falls in the past cycle (`[pastCycleStart, start)`).
  bool inPastCycle(DateTime d) =>
      !d.isBefore(pastCycleStart) && d.isBefore(start);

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

    // Only a harvest recorded as sold to a bagsakan is a delivery to one; a
    // sale to a trader or the cooperative says nothing about where the farmer
    // drops off produce.
    final farmerReports = reports
        .where((r) =>
            r.farmerId == farmerId &&
            r.soldToChannel == SalesChannel.bagsakan)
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

  /// Per-bagsakan supply vs. demand for every crop, with the records behind
  /// each figure:
  ///
  /// * **Expected supply** — active declarations harvesting inside [window],
  ///   placed at the bagsakan named on the declaration or, failing that, the
  ///   farmer's expected bagsakan ([expectedBagsakanForFarmer]). A planting
  ///   no record places is counted at no bagsakan (see [unroutedSupply]).
  /// * **Delivered** — harvests recorded as sold to the bagsakan during the
  ///   past cycle (the same number of days immediately before [window]).
  /// * **Demand** — what technicians recorded for the bagsakan per 90 days,
  ///   scaled to [window].
  ///
  /// Every total is summed from the [BagsakanCropSupply.contributions] and
  /// [BagsakanCropSupply.deliveries] it carries, so a drill-down listing
  /// those records always adds up to the figure shown above it.
  static List<BagsakanSaturationSummary> forBagsakans({
    required List<Bagsakan> bagsakans,
    required List<CropDeclaration> declarations,
    required List<ProductionReport> reports,
    Map<String, Profile> profilesById = const {},
    SaturationWindow? window,
  }) {
    if (bagsakans.isEmpty) return const [];
    final w = window ?? SaturationWindow.next(defaultWindowDays);
    final router = _BagsakanRouter(
      bagsakans: bagsakans,
      declarations: declarations,
      reports: reports,
      profilesById: profilesById,
    );

    // bagsakan id → crop id → records.
    final counted = <String, Map<String, List<BagsakanSupplyContribution>>>{};
    final later = <String, Map<String, List<BagsakanSupplyContribution>>>{};
    final delivered = <String, Map<String, List<BagsakanDelivery>>>{};

    for (final d in declarations) {
      if (!d.status.isActive) continue;
      final route = router.route(d);
      if (route == null) continue;
      (w.contains(d.expectedHarvestDate) ? counted : later)
          .putIfAbsent(route.bagsakanId, () => {})
          .putIfAbsent(d.cropId, () => [])
          .add(BagsakanSupplyContribution(
            declaration: d,
            routing: route.routing,
            routingSince: route.since,
          ));
    }

    for (final r in reports) {
      if (!w.inPastCycle(r.harvestedOn)) continue;
      final place = router.attribute(r);
      if (place == null) continue;
      // The crop comes from the report's declaration; a report whose
      // declaration is missing cannot be attributed to a crop, so it is
      // left out rather than counted as the first crop in the catalog.
      final decl = router.declById[r.declarationId];
      if (decl == null) continue;
      delivered
          .putIfAbsent(place.bagsakanId, () => {})
          .putIfAbsent(decl.cropId, () => [])
          .add(BagsakanDelivery(
            report: r,
            declaration: decl,
            attribution: place.attribution,
          ));
    }

    final summaries = <BagsakanSaturationSummary>[];
    for (final b in bagsakans) {
      // Every catalog crop, plus any other crop a record here names — a
      // planting is never dropped for being outside the catalog.
      final cropIds = <String>{
        ...CropCatalog.crops.map((c) => c.id),
        ...?counted[b.id]?.keys,
        ...?delivered[b.id]?.keys,
        ...?later[b.id]?.keys,
      };
      final byCrop = <BagsakanCropSupply>[];
      for (final cropId in cropIds) {
        final contributions = [...?counted[b.id]?[cropId]]
          ..sort(BagsakanSupplyContribution.byHarvestDate);
        final outside = [...?later[b.id]?[cropId]]
          ..sort(BagsakanSupplyContribution.byHarvestDate);
        final deliveries = [...?delivered[b.id]?[cropId]]
          ..sort((x, y) => y.report.harvestedOn.compareTo(x.report.harvestedOn));

        final expectedKg =
            contributions.fold<double>(0, (s, c) => s + c.expectedYieldKg);
        final deliveredKg =
            deliveries.fold<double>(0, (s, d) => s + d.report.actualYieldKg);
        // Bagsakan demand is recorded per 90-day cycle; scale to the window.
        final dem = b.demandForCropTons(cropId) * (w.days / 90.0);
        final exp = expectedKg / 1000.0;
        final idx = dem <= 0 ? 0.0 : exp / dem;
        byCrop.add(BagsakanCropSupply(
          bagsakanId: b.id,
          cropId: cropId,
          expectedSupplyTons: exp,
          deliveredSupplyTons: deliveredKg / 1000.0,
          demandTons: dem,
          index: idx,
          level: levelForIndex(idx),
          farmerCount: contributions.map((c) => c.farmerId).toSet().length,
          demandRecorded: b.hasRecordedDemandFor(cropId),
          contributions: List.unmodifiable(contributions),
          deliveries: List.unmodifiable(deliveries),
          outsideWindow: List.unmodifiable(outside),
        ));
      }
      byCrop.sort((a, b) => b.index.compareTo(a.index));
      summaries.add(BagsakanSaturationSummary(
        bagsakan: b,
        byCrop: byCrop,
        recordedDeliveryCount:
            byCrop.fold<int>(0, (s, c) => s + c.deliveries.length),
        window: w,
      ));
    }
    return summaries;
  }

  /// Active declarations harvesting inside [window] that no record places at
  /// a registered bagsakan. Their supply is real but counted at none, so a
  /// screen that totals the bagsakans can say how much it leaves out.
  static List<CropDeclaration> unroutedSupply({
    required List<Bagsakan> bagsakans,
    required List<CropDeclaration> declarations,
    required List<ProductionReport> reports,
    Map<String, Profile> profilesById = const {},
    SaturationWindow? window,
  }) {
    final w = window ?? SaturationWindow.next(defaultWindowDays);
    final router = _BagsakanRouter(
      bagsakans: bagsakans,
      declarations: declarations,
      reports: reports,
      profilesById: profilesById,
    );
    return [
      for (final d in declarations)
        if (d.status.isActive &&
            w.contains(d.expectedHarvestDate) &&
            router.route(d) == null)
          d,
    ]..sort(BagsakanSupplyContribution.compareDeclarations);
  }
}

/// Places plantings and harvests at registered bagsakans — the one set of
/// rules behind [SaturationEngine.forBagsakans] and
/// [SaturationEngine.unroutedSupply], so the two can never disagree.
class _BagsakanRouter {
  _BagsakanRouter({
    required this.bagsakans,
    required this.declarations,
    required this.reports,
    required this.profilesById,
  })  : _validIds = {for (final b in bagsakans) b.id},
        _byLowerName = {
          for (final b in bagsakans) b.name.toLowerCase().trim(): b.id,
        },
        declById = {for (final d in declarations) d.id: d};

  final List<Bagsakan> bagsakans;
  final List<CropDeclaration> declarations;
  final List<ProductionReport> reports;
  final Map<String, Profile> profilesById;
  final Map<String, CropDeclaration> declById;
  final Set<String> _validIds;
  final Map<String, String> _byLowerName;

  /// Expected bagsakan per farmer, computed once per farmer.
  final Map<String, ExpectedBagsakan?> _expectedByFarmer = {};

  /// Where [d]'s harvest is expected to be dropped off: the bagsakan named on
  /// the declaration, else the farmer's expected bagsakan. Null when no
  /// record places it — never a default bagsakan.
  ({String bagsakanId, SupplyRouting routing, DateTime? since})? route(
      CropDeclaration d) {
    if (d.bagsakanId != null && _validIds.contains(d.bagsakanId)) {
      return (
        bagsakanId: d.bagsakanId!,
        routing: SupplyRouting.declaration,
        since: null,
      );
    }
    final expected = _expectedByFarmer.putIfAbsent(
      d.farmerId,
      () => SaturationEngine.expectedBagsakanForFarmer(
        farmerId: d.farmerId,
        bagsakans: bagsakans,
        reports: reports,
        declarations: declarations,
        profile: profilesById[d.farmerId],
      ),
    );
    if (expected == null) return null;
    return (
      bagsakanId: expected.bagsakanId,
      routing: SupplyRouting.fromBasis(expected.basis),
      since: expected.since,
    );
  }

  /// Which bagsakan [r] was delivered to. Only a harvest recorded as sold to
  /// a bagsakan is a delivery; one that names no registered bagsakan cannot
  /// be placed and is left out rather than credited to an arbitrary one.
  ({String bagsakanId, DeliveryAttribution attribution})? attribute(
      ProductionReport r) {
    if (r.soldToChannel != SalesChannel.bagsakan) return null;
    if (r.bagsakanId != null && _validIds.contains(r.bagsakanId)) {
      return (
        bagsakanId: r.bagsakanId!,
        attribution: DeliveryAttribution.report,
      );
    }
    final buyer = r.buyerName?.toLowerCase().trim();
    final byName = buyer == null ? null : _byLowerName[buyer];
    if (byName != null) {
      return (bagsakanId: byName, attribution: DeliveryAttribution.buyerName);
    }
    final decl = declById[r.declarationId];
    if (decl?.bagsakanId != null && _validIds.contains(decl!.bagsakanId)) {
      return (
        bagsakanId: decl.bagsakanId!,
        attribution: DeliveryAttribution.declaration,
      );
    }
    return null;
  }
}

/// How a planting's expected harvest was placed at a bagsakan, in the order
/// [SaturationEngine.forBagsakans] tries them.
enum SupplyRouting {
  declaration('Bagsakan named on this declaration'),
  lastDelivery('Farmer\'s last recorded bagsakan delivery'),
  interview('Usual bagsakan recorded by the technician'),
  latestDeclaration('Bagsakan named on the farmer\'s latest declaration');

  const SupplyRouting(this.label);
  final String label;

  static SupplyRouting fromBasis(ExpectedBagsakanBasis basis) =>
      switch (basis) {
        ExpectedBagsakanBasis.lastDelivery => SupplyRouting.lastDelivery,
        ExpectedBagsakanBasis.interview => SupplyRouting.interview,
        ExpectedBagsakanBasis.declaration => SupplyRouting.latestDeclaration,
      };
}

/// How a recorded harvest was attributed to a bagsakan.
enum DeliveryAttribution {
  report('Bagsakan recorded on the harvest report'),
  buyerName('Buyer named on the report is this bagsakan'),
  declaration('Bagsakan named on the planting');

  const DeliveryAttribution(this.label);
  final String label;
}

/// One planting counted in (or bound for) a bagsakan's supply.
class BagsakanSupplyContribution {
  const BagsakanSupplyContribution({
    required this.declaration,
    required this.routing,
    this.routingSince,
  });

  final CropDeclaration declaration;

  /// Why this planting is counted at this bagsakan.
  final SupplyRouting routing;

  /// Date of the record the routing was inferred from, when there is one.
  final DateTime? routingSince;

  String get farmerId => declaration.farmerId;
  double get expectedYieldKg => declaration.expectedYieldKg;

  static int byHarvestDate(
          BagsakanSupplyContribution a, BagsakanSupplyContribution b) =>
      compareDeclarations(a.declaration, b.declaration);

  static int compareDeclarations(CropDeclaration a, CropDeclaration b) {
    final byDate = a.expectedHarvestDate.compareTo(b.expectedHarvestDate);
    return byDate != 0 ? byDate : a.id.compareTo(b.id);
  }
}

/// One recorded harvest counted in a bagsakan's past-cycle deliveries.
class BagsakanDelivery {
  const BagsakanDelivery({
    required this.report,
    required this.declaration,
    required this.attribution,
  });

  final ProductionReport report;

  /// The planting the harvest came from (it carries the crop).
  final CropDeclaration declaration;
  final DeliveryAttribution attribution;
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
    this.contributions = const [],
    this.deliveries = const [],
    this.outsideWindow = const [],
  });

  final String bagsakanId;
  final String cropId;

  /// Standing crop volume expected to be dropped off here in the next window
  /// — the sum of [contributions].
  final double expectedSupplyTons;

  /// Harvest volume recorded as delivered (`gn bagsak`) here during the past
  /// cycle — the same number of days immediately before the window. The sum
  /// of [deliveries].
  final double deliveredSupplyTons;

  /// The plantings summed into [expectedSupplyTons], one per declaration,
  /// each with how it was placed at this bagsakan.
  final List<BagsakanSupplyContribution> contributions;

  /// The harvests summed into [deliveredSupplyTons].
  final List<BagsakanDelivery> deliveries;

  /// Active plantings bound for this bagsakan whose expected harvest falls
  /// outside the window — real, but not part of [expectedSupplyTons].
  final List<BagsakanSupplyContribution> outsideWindow;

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

  /// Distinct farmers among [contributions].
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

  /// Distinct farmers expected to deliver here in the window, across crops.
  int get farmerCount => {
        for (final c in byCrop)
          for (final x in c.contributions) x.farmerId,
      }.length;

  /// Start of the past cycle [totalDeliveredTons] covers.
  DateTime get pastCycleStart => window.pastCycleStart;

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

  /// Crops near balance with recorded demand — neither open nor oversupplied.
  List<BagsakanCropSupply> get moderateCrops => byCrop
      .where((c) => c.demandRecorded && c.level == SaturationLevel.moderate)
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

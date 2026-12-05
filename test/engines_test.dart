import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/logic/crop_calendar_engine.dart';
import 'package:agrisense/core/logic/financial_engine.dart';
import 'package:agrisense/core/logic/recommendation_engine.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/core/logic/suitability_engine.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the bundled JSON assets straight off disk, so these tests exercise the
/// same calibration the app ships with rather than hand-written fixtures.
List<dynamic> _asset(String name) =>
    jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

MarketDataset _market() => MarketDataset.fromJson(
      agronomics: _asset('crop_agronomics'),
      costs: _asset('production_costs'),
      prices: _asset('market_prices_monthly'),
      demand: _asset('demand_baselines'),
    );

AgronomyDataset _agronomy() => AgronomyDataset.fromJson(
      varieties: _asset('crop_varieties'),
      stages: _asset('crop_growth_stages'),
      schedule: _asset('crop_activity_schedule'),
      suitability: _asset('barangay_suitability'),
    );

/// Harvest defaults to inside the saturation window, since the index only
/// counts supply arriving in the period it divides by.
CropDeclaration _declaration({
  required String id,
  required String cropId,
  required double yieldKg,
  DateTime? harvest,
  String barangay = 'Igpaho',
  DeclarationStatus status = DeclarationStatus.active,
}) =>
    CropDeclaration(
      id: id,
      farmerId: 'f1',
      farmId: 'farm1',
      cropId: cropId,
      variety: 'Galaxy',
      areaHa: 1,
      plantingDate: DateTime(2026, 1, 1),
      expectedHarvestDate:
          harvest ?? DateTime.now().add(const Duration(days: 30)),
      expectedYieldKg: yieldKg,
      barangay: barangay,
      status: status,
    );

void main() {
  group('Financial projection realism', () {
    // The adviser's sanity check: a realistic two-hectare planting should
    // project into the millions. If a future calibration change quietly breaks
    // that, this fails rather than the figure silently drifting.
    test('2 ha of tomato projects over 1M pesos of revenue', () {
      final cal = _market().forCrop('tomato')!;
      const areaHa = 2.0;
      final result = FinancialEngine.projection(
        expectedYieldKg: cal.meanYieldKgPerHa * areaHa,
        projectedPricePerKg: cal.baselinePricePerKg,
        areaHa: areaHa,
        expenses: const [],
        estimatedExpensesIfEmpty: cal.totalCostPerHa * areaHa,
      );

      expect(result.revenue, greaterThan(1000000));
      expect(result.netIncome, greaterThan(0));
      expect(result.isProfitable, isTrue);
    });

    test('ROI and break-even stay internally consistent', () {
      final result = FinancialEngine.projection(
        expectedYieldKg: 10000,
        projectedPricePerKg: 40,
        areaHa: 1,
        expenses: const [],
        estimatedExpensesIfEmpty: 100000,
      );

      expect(result.revenue, 400000);
      expect(result.netIncome, 300000);
      expect(result.roi, closeTo(3.0, 1e-9));
      expect(result.breakEvenYieldKg, closeTo(2500, 1e-9));
      expect(result.breakEvenPricePerKg, closeTo(10, 1e-9));
    });
  });

  group('Declaration status', () {
    // Rows written under the retired BAW → Technician → MAO approval chain must
    // still load after the collapse to active/harvested/cancelled.
    test('legacy approval values map onto the surviving states', () {
      for (final legacy in const [
        'draft',
        'pending',
        'baw_approved',
        'technician_verified',
        'approved',
        'correction_requested',
      ]) {
        expect(DeclarationStatus.fromWire(legacy), DeclarationStatus.active,
            reason: '$legacy should become active');
      }
      expect(DeclarationStatus.fromWire('rejected'),
          DeclarationStatus.cancelled);
      expect(DeclarationStatus.fromWire('harvested'),
          DeclarationStatus.harvested);
      expect(DeclarationStatus.fromWire(null), DeclarationStatus.active);
    });

    test('only active declarations count toward projected supply', () {
      final declarations = [
        _declaration(id: 'a', cropId: 'ampalaya', yieldKg: 12000),
        _declaration(
            id: 'b',
            cropId: 'ampalaya',
            yieldKg: 12000,
            status: DeclarationStatus.harvested),
        _declaration(
            id: 'c',
            cropId: 'ampalaya',
            yieldKg: 12000,
            status: DeclarationStatus.cancelled),
      ];
      final result = SaturationEngine.forCrop(
        cropId: 'ampalaya',
        declarations: declarations,
        demand: const DemandFigure(
            tons: 100, source: DemandSource.cooperative, contributorCount: 1),
      );
      expect(result.expectedSupplyTons, 12.0);
      expect(result.contributingDeclarations, 1);
    });
  });

  group('Saturation', () {
    test('index bands split at 0.85 and 1.15', () {
      expect(SaturationEngine.levelForIndex(0.5), SaturationLevel.low);
      expect(SaturationEngine.levelForIndex(1.0), SaturationLevel.moderate);
      expect(SaturationEngine.levelForIndex(1.5), SaturationLevel.high);
    });

    test('demand provenance is carried through to the result', () {
      final result = SaturationEngine.forCrop(
        cropId: 'ampalaya',
        declarations: const [],
        demand: const DemandFigure(
            tons: 40, source: DemandSource.cooperative, contributorCount: 3),
      );
      expect(result.demandSource, DemandSource.cooperative);
      expect(result.demand.provenance, contains('3 cooperative'));
    });

    test('monthly matrix buckets supply into its harvest month', () {
      final declarations = [
        _declaration(
            id: 'a',
            cropId: 'ampalaya',
            yieldKg: 5000,
            harvest: DateTime(2026, 2, 10)),
        _declaration(
            id: 'b',
            cropId: 'ampalaya',
            yieldKg: 7000,
            harvest: DateTime(2026, 2, 25)),
      ];
      final matrix = SaturationEngine.monthlyMatrix(
        declarations: declarations,
        demandFor: (cropId, month) => const DemandFigure(
            tons: 10, source: DemandSource.cooperative, contributorCount: 1),
        from: DateTime(2026, 1, 1),
        months: 3,
      );

      expect(matrix.at('ampalaya', DateTime(2026, 1, 1))!.supplyTons, 0);
      expect(matrix.at('ampalaya', DateTime(2026, 2, 1))!.supplyTons, 12.0);
      // 12 t against 10 t of demand is an oversupply.
      expect(matrix.at('ampalaya', DateTime(2026, 2, 1))!.level,
          SaturationLevel.high);
    });

    test('supply is grouped by barangay', () {
      final byBarangay = SaturationEngine.supplyByBarangay([
        _declaration(
            id: 'a', cropId: 'ampalaya', yieldKg: 3000, barangay: 'Igpaho'),
        _declaration(
            id: 'b', cropId: 'ampalaya', yieldKg: 2000, barangay: 'Igpaho'),
        _declaration(id: 'c', cropId: 'okra', yieldKg: 1000, barangay: 'Male'),
      ]);
      expect(byBarangay['Igpaho']!['ampalaya'], 5.0);
      expect(byBarangay['Male']!['okra'], 1.0);
    });

    test(
        'infers expected bagsakan from previous harvest and computes per-bagsakan supply vs demand',
        () {
      const bagsakans = [
        Bagsakan(
          id: 'b-tubungan',
          name: 'Tubungan Municipal Bagsakan',
          barangay: 'Zone I (Poblacion)',
          capacityTons: 50,
          cropDemandTons: {'ampalaya': 10, 'tomato': 15},
        ),
        Bagsakan(
          id: 'b-guimbal',
          name: 'Guimbal Trading Post',
          barangay: 'Zone I (Poblacion)',
          capacityTons: 40,
          cropDemandTons: {'ampalaya': 12, 'tomato': 10},
        ),
      ];

      final pastReport = ProductionReport(
        id: 'rep-1',
        declarationId: 'decl-past',
        farmerId: 'f1',
        actualYieldKg: 4000,
        actualPricePerKg: 40,
        harvestedOn: DateTime.now().subtract(const Duration(days: 20)),
        soldToChannel: SalesChannel.bagsakan,
        bagsakanId: 'b-guimbal',
        buyerName: 'Guimbal Trading Post',
      );

      final inferred = SaturationEngine.expectedBagsakanIdForFarmer(
        farmerId: 'f1',
        bagsakans: bagsakans,
        reports: [pastReport],
      );
      expect(inferred, 'b-guimbal');

      // Active declaration by f1 without explicit bagsakanId projects onto b-guimbal.
      final activeDecl =
          _declaration(id: 'd-next', cropId: 'ampalaya', yieldKg: 15000);
      final pastDecl = _declaration(
        id: 'decl-past',
        cropId: 'tomato',
        yieldKg: 4000,
        status: DeclarationStatus.harvested,
      );

      final summaries = SaturationEngine.forBagsakans(
        bagsakans: bagsakans,
        declarations: [activeDecl, pastDecl],
        reports: [pastReport],
      );

      final guimbal =
          summaries.firstWhere((s) => s.bagsakan.id == 'b-guimbal');
      // 15 tons expected supply vs 12 tons demand -> oversupplied (index = 1.25)
      final ampalayaAtGuimbal = guimbal.forCrop('ampalaya')!;
      expect(ampalayaAtGuimbal.expectedSupplyTons, 15.0);
      expect(ampalayaAtGuimbal.demandTons, 12.0);
      expect(ampalayaAtGuimbal.level, SaturationLevel.high);

      // Tomato has 0 standing supply vs 10 tons demand -> low supply (good to plant)
      // and 4 tons recorded past delivery.
      final tomatoAtGuimbal = guimbal.forCrop('tomato')!;
      expect(tomatoAtGuimbal.expectedSupplyTons, 0.0);
      expect(tomatoAtGuimbal.deliveredSupplyTons, 4.0);
      expect(tomatoAtGuimbal.level, SaturationLevel.low);

      final info = SaturationEngine.expectedBagsakanForFarmer(
        farmerId: 'f1',
        bagsakans: bagsakans,
        reports: [pastReport],
      );
      expect(info?.basis, ExpectedBagsakanBasis.lastDelivery);
    });

    test('never assigns a farmer to a bagsakan nobody recorded', () {
      const bagsakans = [
        Bagsakan(
          id: 'b-only',
          name: 'Only Bagsakan',
          barangay: 'Zone I (Poblacion)',
          capacityTons: 50,
          cropDemandTons: {'ampalaya': 10},
        ),
      ];
      final decl =
          _declaration(id: 'd1', cropId: 'ampalaya', yieldKg: 20000);

      expect(
        SaturationEngine.expectedBagsakanForFarmer(
          farmerId: 'f1',
          bagsakans: bagsakans,
          declarations: [decl],
        ),
        isNull,
      );

      // With no recorded drop-off point the declaration is not projected
      // onto the only bagsakan, so its supply stays at zero.
      final summary = SaturationEngine.forBagsakans(
        bagsakans: bagsakans,
        declarations: [decl],
        reports: const [],
      ).single;
      expect(summary.forCrop('ampalaya')!.expectedSupplyTons, 0.0);
    });

    test('delivered volume only counts the past cycle, not all-time history',
        () {
      const bagsakans = [
        Bagsakan(
          id: 'b1',
          name: 'B1',
          barangay: 'Zone I (Poblacion)',
          capacityTons: 50,
          cropDemandTons: {'okra': 10},
        ),
      ];
      final decl = _declaration(
        id: 'd-old',
        cropId: 'okra',
        yieldKg: 1000,
        status: DeclarationStatus.harvested,
      );
      ProductionReport report(String id, int daysAgo, double kg) =>
          ProductionReport(
            id: id,
            declarationId: 'd-old',
            farmerId: 'f1',
            actualYieldKg: kg,
            actualPricePerKg: 30,
            harvestedOn: DateTime.now().subtract(Duration(days: daysAgo)),
            soldToChannel: SalesChannel.bagsakan,
            bagsakanId: 'b1',
          );

      final summary = SaturationEngine.forBagsakans(
        bagsakans: bagsakans,
        declarations: [decl],
        reports: [report('recent', 30, 2000), report('stale', 400, 9000)],
      ).single;
      expect(summary.forCrop('okra')!.deliveredSupplyTons, closeTo(2.0, 1e-9));
    });

    test(
        'each bagsakan total is the sum of the records it lists, with why '
        'each one is there', () {
      const bagsakans = [
        Bagsakan(
          id: 'b1',
          name: 'Tubungan Municipal Bagsakan',
          barangay: 'Zone I (Poblacion)',
          cropDemandTons: {'ampalaya': 2},
        ),
        Bagsakan(
          id: 'b2',
          name: 'Guimbal Trading Post',
          barangay: 'Zone I (Poblacion)',
          cropDemandTons: {'ampalaya': 2},
        ),
      ];
      final now = DateTime.now();
      CropDeclaration planting(
        String id,
        String farmerId,
        double kg, {
        String? bagsakanId,
        int harvestInDays = 30,
        DeclarationStatus status = DeclarationStatus.active,
      }) =>
          CropDeclaration(
            id: id,
            farmerId: farmerId,
            farmId: 'farm-$farmerId',
            cropId: 'ampalaya',
            variety: 'Galaxy',
            areaHa: kg / 12000,
            plantingDate: now.subtract(const Duration(days: 40)),
            expectedHarvestDate: now.add(Duration(days: harvestInDays)),
            expectedYieldKg: kg,
            barangay: 'Igpaho',
            status: status,
            bagsakanId: bagsakanId,
          );
      ProductionReport sale(
        String id,
        String declarationId,
        String farmerId,
        double kg,
        int daysAgo, {
        SalesChannel channel = SalesChannel.bagsakan,
        String? bagsakanId,
        String? buyerName,
      }) =>
          ProductionReport(
            id: id,
            declarationId: declarationId,
            farmerId: farmerId,
            actualYieldKg: kg,
            actualPricePerKg: 45,
            harvestedOn: now.subtract(Duration(days: daysAgo)),
            soldToChannel: channel,
            bagsakanId: bagsakanId,
            buyerName: buyerName,
          );

      const harvested = DeclarationStatus.harvested;
      final declarations = [
        // f1: the technician recorded b2 as where f1 delivers.
        planting('f1-a', 'f1', 480),
        planting('f1-b', 'f1', 240, bagsakanId: 'b-gone'), // not registered
        // f2: names b1 on one planting; the other names none.
        planting('f2-named', 'f2', 600, bagsakanId: 'b1'),
        planting('f2-second', 'f2', 360),
        planting('f2-late', 'f2', 400, bagsakanId: 'b1', harvestInDays: 120),
        // f3: last delivered to b1; a later cooperative sale says nothing
        // about where f3 drops off produce, even with a bagsakan id on it.
        planting('f3-a', 'f3', 720),
        planting('f3-past', 'f3', 480, status: harvested),
        planting('f3-past2', 'f3', 300, status: harvested),
        // f4: nothing on record says where f4 delivers.
        planting('f4-a', 'f4', 500),
        // f5, f6: past deliveries placed by buyer name and by declaration.
        planting('f5-past', 'f5', 200, status: harvested),
        planting('f6-past', 'f6', 150, bagsakanId: 'b2', status: harvested),
      ];
      final reports = [
        sale('f3-bagsakan', 'f3-past', 'f3', 450, 30, bagsakanId: 'b1'),
        sale('f3-coop', 'f3-past2', 'f3', 300, 10,
            channel: SalesChannel.cooperative, bagsakanId: 'b2'),
        sale('f5-buyer', 'f5-past', 'f5', 200, 40,
            buyerName: '  guimbal trading post '),
        sale('f6-decl', 'f6-past', 'f6', 150, 50),
      ];
      const profiles = {
        'f1': Profile(
            id: 'f1',
            firstName: 'A',
            lastName: 'One',
            role: UserRole.farmer,
            defaultBagsakanId: 'b2'),
        'f2': Profile(
            id: 'f2', firstName: 'B', lastName: 'Two', role: UserRole.farmer),
      };
      final window = SaturationWindow.next(90);

      final summaries = SaturationEngine.forBagsakans(
        bagsakans: bagsakans,
        declarations: declarations,
        reports: reports,
        profilesById: profiles,
        window: window,
      );
      final s1 = summaries.firstWhere((s) => s.bagsakan.id == 'b1');
      final s2 = summaries.firstWhere((s) => s.bagsakan.id == 'b2');
      final b1 = s1.forCrop('ampalaya')!;
      final b2 = s2.forCrop('ampalaya')!;
      Map<String, SupplyRouting> routing(BagsakanCropSupply c) =>
          {for (final x in c.contributions) x.declaration.id: x.routing};

      expect(routing(b1), {
        'f2-named': SupplyRouting.declaration,
        'f2-second': SupplyRouting.latestDeclaration,
        'f3-a': SupplyRouting.lastDelivery,
      });
      expect(b1.expectedSupplyTons, closeTo(1.68, 1e-9));
      expect(b1.farmerCount, 2, reason: 'f2 has two plantings, counted once');
      expect(b1.outsideWindow.map((x) => x.declaration.id), ['f2-late']);
      expect(
        b1.contributions
            .firstWhere((x) => x.declaration.id == 'f3-a')
            .routingSince,
        isNotNull,
        reason: 'the delivery it was inferred from has a date',
      );
      expect(b1.deliveries.map((d) => (d.report.id, d.attribution)),
          [('f3-bagsakan', DeliveryAttribution.report)]);
      expect(b1.deliveredSupplyTons, closeTo(0.45, 1e-9));

      // A planting naming an unregistered bagsakan falls back to what the
      // technician recorded for the farmer.
      expect(routing(b2), {
        'f1-a': SupplyRouting.interview,
        'f1-b': SupplyRouting.interview,
      });
      expect(b2.expectedSupplyTons, closeTo(0.72, 1e-9));
      expect(b2.farmerCount, 1);
      expect({for (final d in b2.deliveries) d.report.id: d.attribution}, {
        'f5-buyer': DeliveryAttribution.buyerName,
        'f6-decl': DeliveryAttribution.declaration,
      });
      expect(b2.deliveredSupplyTons, closeTo(0.35, 1e-9),
          reason: 'the cooperative sale is not a bagsakan delivery');

      expect(s1.farmerCount, 2);
      expect(s1.recordedDeliveryCount, 1);
      expect(s2.recordedDeliveryCount, 2);

      // f4's planting is real supply that no record places anywhere: it is
      // listed, not credited to a bagsakan.
      expect(
        SaturationEngine.unroutedSupply(
          bagsakans: bagsakans,
          declarations: declarations,
          reports: reports,
          profilesById: profiles,
          window: window,
        ).map((d) => d.id),
        ['f4-a'],
      );
    });
  });

  group('Land suitability', () {
    test('bands cut on the adviser\'s 50/70/80 thresholds', () {
      expect(SuitabilityBand.forIndex(0.49), SuitabilityBand.marginal);
      expect(SuitabilityBand.forIndex(0.50), SuitabilityBand.moderate);
      expect(SuitabilityBand.forIndex(0.69), SuitabilityBand.moderate);
      expect(SuitabilityBand.forIndex(0.70), SuitabilityBand.suitable);
      expect(SuitabilityBand.forIndex(0.79), SuitabilityBand.suitable);
      expect(SuitabilityBand.forIndex(0.80), SuitabilityBand.verySuitable);
    });

    test('every barangay in the catalog is mapped for every crop', () {
      final agronomy = _agronomy();
      expect(agronomy.barangays.length, AppConstants.barangays.length);

      for (final barangay in AppConstants.barangays) {
        for (final crop in CropCatalog.crops) {
          final result = SuitabilityEngine.forCrop(
            barangay: barangay,
            cropId: crop.id,
            agronomy: agronomy,
          );
          expect(result.isMapped, isTrue,
              reason: '${crop.id} in $barangay should be mapped');
          expect(result.yieldIndex, inInclusiveRange(0.0, 1.0));
        }
      }
    });

    test('unmapped barangays fall back to the soil score and say so', () {
      final result = SuitabilityEngine.forCrop(
        barangay: 'Nowhere',
        cropId: 'ampalaya',
        agronomy: _agronomy(),
        fallbackSoilScore: 0.72,
      );
      expect(result.isMapped, isFalse);
      expect(result.yieldIndex, 0.72);
      expect(result.band, SuitabilityBand.suitable);
    });

    test('barangay ranking differs between barangays', () {
      final agronomy = _agronomy();
      final a = SuitabilityEngine.rankCropsForBarangay(
          barangay: AppConstants.barangays.first, agronomy: agronomy);
      final b = SuitabilityEngine.rankCropsForBarangay(
          barangay: AppConstants.barangays.last, agronomy: agronomy);
      expect(a, isNotEmpty);
      expect(b, isNotEmpty);
      // The whole point of the map: location changes the numbers.
      expect(a.first.yieldIndex == b.first.yieldIndex, isFalse);
    });
  });

  group('Crop calendar', () {
    test('nursery crops schedule work before the transplant date', () {
      final agronomy = _agronomy();
      // Tomato is raised from seedlings; ampalaya is direct-seeded.
      expect(agronomy.usesSeedlings('tomato'), isTrue);
      expect(agronomy.usesSeedlings('ampalaya'), isFalse);

      final plantingDate = DateTime(2026, 6, 1);
      final sowing = CropCalendarEngine.sowingDateFor(
        cropId: 'tomato',
        plantingDate: plantingDate,
        agronomy: agronomy,
      );
      expect(sowing, isNotNull);
      expect(sowing!.isBefore(plantingDate), isTrue);
      expect(plantingDate.difference(sowing).inDays,
          agronomy.nurseryDaysFor('tomato'));

      expect(
        CropCalendarEngine.sowingDateFor(
          cropId: 'ampalaya',
          plantingDate: plantingDate,
          agronomy: agronomy,
        ),
        isNull,
      );
    });

    test('plan expands the protocol against the real planting date', () {
      final agronomy = _agronomy();
      final declaration = _declaration(
          id: 'd1', cropId: 'tomato', yieldKg: 20000);
      final plan = CropCalendarEngine.plan(
          declaration: declaration, agronomy: agronomy);

      expect(plan, isNotEmpty);
      // Ordered by date, and day 0 lands exactly on the planting date.
      for (var i = 1; i < plan.length; i++) {
        expect(plan[i].scheduledOn.isBefore(plan[i - 1].scheduledOn), isFalse);
      }
      final dayZero = plan.firstWhere((a) => a.daysAfterPlanting == 0);
      expect(dayZero.scheduledOn, DateTime(2026, 1, 1));

      // Land prep and nursery work precede planting.
      expect(plan.any((a) => a.daysAfterPlanting < 0), isTrue);
    });

    test('variety maturity shifts the harvest date', () {
      final agronomy = _agronomy();
      final varieties = agronomy.varietiesFor('tomato');
      expect(varieties.length, greaterThan(1));

      final early = varieties.reduce(
          (a, b) => a.maturityDays <= b.maturityDays ? a : b);
      final late = varieties.reduce(
          (a, b) => a.maturityDays >= b.maturityDays ? a : b);

      final plantingDate = DateTime(2026, 6, 1);
      DateTime harvestFor(String variety) =>
          CropCalendarEngine.harvestDateFor(
            cropId: 'tomato',
            plantingDate: plantingDate,
            agronomy: agronomy,
            variety: variety,
            fallbackGrowthDays: 75,
          );

      expect(harvestFor(early.name).isBefore(harvestFor(late.name)), isTrue);
    });

    test('rescheduling preserves work the farmer already acted on', () {
      final agronomy = _agronomy();
      final declaration =
          _declaration(id: 'd1', cropId: 'ampalaya', yieldKg: 12000);
      final original = CropCalendarEngine.plan(
          declaration: declaration, agronomy: agronomy);

      final done = original.first
          .copyWith(status: PlannedActivityStatus.done);
      final existing = [done, ...original.skip(1)];

      final moved = declaration.copyWith(
          plantingDate: DateTime(2026, 2, 1));
      final rescheduled = CropCalendarEngine.reschedule(
        declaration: moved,
        agronomy: agronomy,
        existing: existing,
      );

      // The completed operation survives untouched...
      final kept = rescheduled.firstWhere((a) => a.id == done.id);
      expect(kept.status, PlannedActivityStatus.done);
      expect(kept.scheduledOn, done.scheduledOn);
      // ...and is not duplicated by the freshly-dated plan.
      expect(
        rescheduled
            .where((a) => a.daysAfterPlanting == done.daysAfterPlanting)
            .length,
        1,
      );
    });
  });

  group('Recommendation', () {
    test('assessment flags a saturated crop as high risk', () {
      final agronomy = _agronomy();
      // Flood the market with ampalaya against a tiny demand figure.
      final declarations = [
        for (var i = 0; i < 30; i++)
          _declaration(id: 'd$i', cropId: 'ampalaya', yieldKg: 12000),
      ];
      final ranked = RecommendationEngine.recommend(
        farm: null,
        allDeclarations: declarations,
        barangay: 'Igpaho',
        calibration: _market().calibrations,
        agronomy: agronomy,
        demand: {
          'ampalaya': const DemandFigure(
              tons: 20, source: DemandSource.cooperative, contributorCount: 1),
        },
      );

      final risk = RecommendationEngine.assess(
        cropId: 'ampalaya',
        areaHa: 1,
        barangay: 'Igpaho',
        plantingDate: DateTime(2026, 1, 15),
        ranked: ranked,
      );

      expect(risk.verdict, RiskVerdict.high);
      expect(risk.reasons, isNotEmpty);
      expect(risk.alternatives, isNotEmpty);
      // Alternatives must not themselves be oversupplied.
      for (final alt in risk.alternatives) {
        expect(alt.saturation.level, isNot(SaturationLevel.high));
      }
    });

    test('yield and price are derived, never zero, for a mapped barangay', () {
      final ranked = RecommendationEngine.recommend(
        farm: null,
        allDeclarations: const [],
        barangay: 'Igpaho',
        calibration: _market().calibrations,
        agronomy: _agronomy(),
      );
      final risk = RecommendationEngine.assess(
        cropId: 'tomato',
        areaHa: 2,
        barangay: 'Igpaho',
        plantingDate: DateTime(2026, 1, 15),
        ranked: ranked,
      );

      expect(risk.expectedYieldKg, greaterThan(0));
      expect(risk.projectedPricePerKg, greaterThan(0));
      expect(risk.projectedRevenue,
          closeTo(risk.expectedYieldKg * risk.projectedPricePerKg, 1e-6));
    });
  });

  group('Activity costing', () {
    test('every activity type maps to an expense category', () {
      for (final a in ActivityType.values) {
        expect(a.defaultExpenseCategory, isA<ExpenseCategory>());
      }
      expect(ActivityType.fertilizing.defaultExpenseCategory,
          ExpenseCategory.fertilizer);
      expect(ActivityType.pestControl.defaultExpenseCategory,
          ExpenseCategory.pesticide);
      expect(ActivityType.planting.defaultExpenseCategory,
          ExpenseCategory.seed);
    });
  });
}

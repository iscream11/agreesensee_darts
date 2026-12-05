import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/logic/registry_audit.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/cooperative.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/demand_signal.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/farm.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Guards the *plausibility* of the seeded demo data.
///
/// Two earlier seeds were wrong in different ways. One put 42 of 50 farmers
/// on one crop at 1.0–1.6 ha each — 655 t of ampalaya against a municipality
/// that absorbs ~125 t a quarter. The next gave single farmers 4–15 t of one
/// vegetable per cycle from 0.3–1.2 ha plots, so a bagsakan chip read "5.67 t
/// (1 farmer)". A smallholder's vegetable plot is a few hundred square metres
/// and gives a few hundred kilograms a cycle; these assertions keep the
/// figures where a farmer, a technician or a panel would recognise them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<CropDeclaration> declarations;
  late List<ProductionReport> reports;
  late List<Profile> profiles;
  late List<Farm> farms;
  late List<Bagsakan> bagsakans;
  late List<DemandSignal> signals;
  late List<Cooperative> cooperatives;
  late MarketDataset market;

  const threshold = AppConstants.singleFarmerCycleReviewKg;

  setUpAll(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cache = LocalCache(prefs);
    await DemoSeed.ensureSeeded(cache);

    declarations = cache
        .readList('crop_declarations')
        .map(CropDeclaration.fromMap)
        .toList();
    reports = cache
        .readList('production_reports')
        .map(ProductionReport.fromMap)
        .toList();
    profiles = cache.readList('profiles').map(Profile.fromMap).toList();
    farms = cache.readList('farms').map(Farm.fromMap).toList();
    bagsakans = cache.readList('bagsakans').map(Bagsakan.fromMap).toList();
    signals =
        cache.readList('demand_signals').map(DemandSignal.fromMap).toList();
    cooperatives =
        cache.readList('cooperatives').map(Cooperative.fromMap).toList();

    List<dynamic> asset(String name) =>
        jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;
    market = MarketDataset.fromJson(
      agronomics: asset('crop_agronomics'),
      costs: asset('production_costs'),
      prices: asset('market_prices_monthly'),
      demand: asset('demand_baselines'),
    );
  });

  List<Profile> farmers() =>
      profiles.where((p) => p.role == UserRole.farmer).toList();
  Map<String, Profile> farmersById() => {for (final f in farmers()) f.id: f};
  Map<String, Farm> farmsById() => {for (final f in farms) f.id: f};
  Map<String, CropDeclaration> declsById() =>
      {for (final d in declarations) d.id: d};

  SaturationWindow window() =>
      SaturationWindow.next(SaturationEngine.defaultWindowDays);

  List<BagsakanSaturationSummary> bagsakanSummaries() =>
      SaturationEngine.forBagsakans(
        bagsakans: bagsakans,
        declarations: declarations,
        reports: reports,
        profilesById: farmersById(),
        window: window(),
      );

  /// Municipal saturation over the standard window, against the demand the
  /// seeded cooperative recorded — the same figures the app computes.
  List<SaturationResult> municipalSaturation() {
    final w = window();
    final cropIds = {
      ...CropCatalog.crops.map((c) => c.id),
      ...signals.map((s) => s.cropId),
    };
    return SaturationEngine.forAllCrops(
      declarations,
      window: w,
      demand: {
        for (final id in cropIds)
          id: DemandFigure.fromSignals(cropId: id, signals: signals, window: w),
      },
    );
  }

  test('the association is a plausible size', () {
    final growers = declarations.map((d) => d.farmerId).toSet();
    expect(growers.length, inInclusiveRange(40, 60),
        reason: 'an association of roughly 50 members');

    for (final f in farms) {
      expect(f.totalAreaHa, inInclusiveRange(0.5, 2.0),
          reason: 'farm ${f.id} of ${f.totalAreaHa} ha is not a smallholding');
    }

    final activeArea = declarations
        .where((d) => d.status.isActive)
        .fold<double>(0, (s, d) => s + d.areaHa);
    expect(activeArea, inInclusiveRange(1.5, 5),
        reason: 'one vegetable plot per member, a few hundred m² each');
  });

  test('every planting is a smallholder vegetable plot on its own farm', () {
    final farmById = farmsById();
    final standingByFarm = <String, double>{};
    for (final d in declarations) {
      expect(d.areaHa, inInclusiveRange(0.02, 0.15),
          reason: '${d.id}: a ${d.cropId} plot of ${d.areaHa} ha '
              '(${(d.areaHa * 10000).round()} m²) is not a smallholder plot');
      final farm = farmById[d.farmId];
      expect(farm, isNotNull, reason: '${d.id} names farm ${d.farmId}');
      expect(farm!.ownerId, d.farmerId);
      expect(d.areaHa, lessThanOrEqualTo(farm.totalAreaHa));
      if (d.status.isActive) {
        standingByFarm[d.farmId] = (standingByFarm[d.farmId] ?? 0) + d.areaHa;
      }
    }
    for (final e in standingByFarm.entries) {
      expect(e.value, lessThanOrEqualTo(farmById[e.key]!.totalAreaHa),
          reason: 'standing plots on ${e.key} exceed the farm');
    }
  });

  test('no farmer expects or harvests a tonne of one crop in one cycle', () {
    for (final d in declarations) {
      expect(d.expectedYieldKg, lessThan(threshold),
          reason: '${d.id}: ${d.expectedYieldKg} kg of ${d.cropId} from '
              '${d.areaHa} ha');
    }
    // Two standing plantings of the same crop are one cycle's supply too.
    final standing = <(String, String), double>{};
    for (final d in declarations.where((d) => d.status.isActive)) {
      final key = (d.farmerId, d.cropId);
      standing[key] = (standing[key] ?? 0) + d.expectedYieldKg;
    }
    for (final e in standing.entries) {
      expect(e.value, lessThan(threshold),
          reason: '${e.key.$1} expects ${e.value} kg of ${e.key.$2}');
    }
    for (final r in reports) {
      expect(r.actualYieldKg, lessThan(threshold),
          reason: '${r.id} records ${r.actualYieldKg} kg from one farmer');
    }
  });

  test('expected yield is plot area × the crop dataset mean yield', () {
    // The same derivation the declaration form uses, so a seeded planting
    // reads exactly like one a farmer or technician would enter.
    for (final d in declarations) {
      final mean = market.calibrations[d.cropId]!.meanYieldKgPerHa;
      expect(d.expectedYieldKg, (d.areaHa * mean).roundToDouble(),
          reason: '${d.id}: ${d.areaHa} ha × ${mean.round()} kg/ha');
    }
    // A recorded harvest lands near what its plot was expected to give.
    final byId = declsById();
    for (final r in reports) {
      final d = byId[r.declarationId]!;
      expect(r.actualYieldKg / d.expectedYieldKg, inInclusiveRange(0.85, 1.05),
          reason: '${r.id}: ${r.actualYieldKg} kg against '
              '${d.expectedYieldKg} kg expected');
      expect(r.lossKg, lessThan(r.actualYieldKg * 0.1));
    }
  });

  test('the MAO record checks have nothing to correct in the demo', () {
    final audit = RegistryAudit.summarize(
      farmers: farmers(),
      staff: profiles
          .where((p) => const {UserRole.technician, UserRole.mao, UserRole.baw}
              .contains(p.role))
          .toList(),
      farms: farms,
      declarations: declarations,
      reports: reports,
      bagsakans: bagsakans,
      yieldCeilingKgPerHa: {
        for (final e in market.calibrations.entries)
          e.key: e.value.maxYieldKgPerHa,
      },
    );
    final findings =
        audit.issues.where((i) => i.severity != IssueSeverity.info).toList();
    expect(findings, isEmpty,
        reason: findings.map((i) => '${i.kind.name}: ${i.message}').join('\n'));
  });

  test('one bagsakan oversupply is the teaching example, from many growers',
      () {
    final summaries = bagsakanSummaries();
    final high = [
      for (final s in summaries)
        for (final c in s.oversuppliedCrops) c,
    ];
    expect(high, hasLength(1),
        reason: 'one bagsakan × crop should read High, not none or many');
    final glut = high.single;
    expect(glut.bagsakanId, DemoSeed.bagsakanTubunganId);
    expect(glut.cropId, 'ampalaya');
    // An oversupply is many small growers landing together — not one farmer
    // with an impossible harvest.
    expect(glut.farmerCount, greaterThanOrEqualTo(5));
    for (final c in glut.contributions) {
      expect(c.expectedYieldKg, lessThan(threshold));
    }

    final moderate = [
      for (final s in summaries)
        for (final c in s.moderateCrops) c,
    ];
    expect(moderate, isNotEmpty,
        reason: 'a near-balance crop shows the middle band');
    final low = [
      for (final s in summaries)
        for (final c in s.lowSupplyCrops) c,
    ];
    expect(low.length, greaterThan(high.length + moderate.length),
        reason: 'most bagsakan × crop pairs should still have room');
  });

  test('every bagsakan figure is the sum of the plantings listed under it', () {
    final w = window();
    final countedIds = <String>[];
    for (final s in bagsakanSummaries()) {
      for (final c in s.byCrop) {
        final kg =
            c.contributions.fold<double>(0, (a, x) => a + x.expectedYieldKg);
        expect(c.expectedSupplyTons, closeTo(kg / 1000, 1e-9));
        final delivered = c.deliveries
            .fold<double>(0, (a, x) => a + x.report.actualYieldKg);
        expect(c.deliveredSupplyTons, closeTo(delivered / 1000, 1e-9));
        expect(c.farmerCount,
            c.contributions.map((x) => x.farmerId).toSet().length);
        for (final x in c.contributions) {
          expect(x.declaration.cropId, c.cropId);
          expect(w.contains(x.declaration.expectedHarvestDate), isTrue);
          countedIds.add(x.declaration.id);
        }
      }
    }
    // Every standing planting harvesting in the window is counted at exactly
    // one bagsakan, and none is left unplaced.
    final inWindow = declarations
        .where((d) => d.status.isActive && w.contains(d.expectedHarvestDate))
        .map((d) => d.id)
        .toList();
    expect(countedIds.toSet().length, countedIds.length,
        reason: 'a planting must not be counted twice');
    expect(countedIds.toSet(), inWindow.toSet());
    expect(
      SaturationEngine.unroutedSupply(
        bagsakans: bagsakans,
        declarations: declarations,
        reports: reports,
        profilesById: farmersById(),
        window: w,
      ),
      isEmpty,
    );
  });

  test('past deliveries went where each farmer usually delivers', () {
    final byFarmer = farmersById();
    for (final r in reports.where((r) => r.soldToChannel == SalesChannel.bagsakan)) {
      final farmer = byFarmer[r.farmerId];
      expect(farmer, isNotNull, reason: '${r.id} names ${r.farmerId}');
      expect(r.bagsakanId, isNotNull);
      expect(r.bagsakanId, farmer!.defaultBagsakanId,
          reason: 'the delivery record and the interview should agree');
      final bagsakan = bagsakans.firstWhere((b) => b.id == r.bagsakanId);
      expect(r.buyerName, bagsakan.name);
    }
  });

  test('municipality-wide, the association leaves room in every rated crop',
      () {
    // 49 smallholders at a few hundred kilograms each cannot glut the demand
    // the cooperative recorded; the oversupply lives at the trading post
    // (see above). Harvest-week congestion is counted in farmers.
    final results = municipalSaturation();
    expect(results.where((r) => r.isRated), isNotEmpty,
        reason: 'the seed records cooperative demand for some crops');
    for (final r in results) {
      expect(r.level, isNot(SaturationLevel.high),
          reason: '${r.cropId}: ${r.expectedSupplyTons} t against '
              '${r.demandTons} t');
      final recorded = signals.any((s) =>
          s.cropId == r.cropId &&
          r.window.overlapDaysInclusive(s.periodStart, s.periodEnd) > 0);
      expect(r.isRated, recorded,
          reason: '${r.cropId} is rated only when demand for it is on '
              'record in the window — never from a baseline');
    }
  });

  test('the cooperative record counts its member accounts', () {
    final coop = cooperatives.singleWhere((c) => c.id == DemoSeed.coopId);
    final members = farmers()
        .where((p) => p.cooperativeId == DemoSeed.coopId)
        .length;
    expect(members, greaterThan(0));
    expect(coop.memberCount, members,
        reason: 'member_count must agree with the member accounts on record');
  });

  test('supply is spread across crops, not piled on one', () {
    final byCrop = <String, int>{};
    for (final d in declarations.where((d) => d.status.isActive)) {
      byCrop[d.cropId] = (byCrop[d.cropId] ?? 0) + 1;
    }
    expect(byCrop.keys.length, greaterThanOrEqualTo(6),
        reason: 'the association should grow a real mix of crops');

    final onBiggest = byCrop.values.reduce((a, b) => a > b ? a : b);
    final total = byCrop.values.reduce((a, b) => a + b);
    expect(onBiggest / total, lessThan(0.5),
        reason: 'no single crop should account for half the declarations');
  });

  test('a finished project exists, with its harvest recorded', () {
    // Without a harvested declaration and a matching production report, the
    // Harvest tab, the realised P&L, and the sold-to capture are all dead
    // screens — nothing to render and nothing to demonstrate.
    final harvested = declarations
        .where((d) => d.status == DeclarationStatus.harvested)
        .toList();
    expect(harvested, isNotEmpty,
        reason: 'at least one completed project is needed');

    expect(reports, isNotEmpty, reason: 'the harvest must be recorded');

    for (final r in reports) {
      expect(
        harvested.any((d) => d.id == r.declarationId),
        isTrue,
        reason: 'production report ${r.id} must point at a harvested crop',
      );
      expect(r.actualYieldKg, greaterThan(0));
      expect(r.actualPricePerKg, greaterThan(0));
    }
  });

  test('the harvest records where the produce went', () {
    // The supply-chain view can only show what was captured. A report with no
    // channel answers none of "diin nagkadto ang supply?".
    for (final r in reports) {
      expect(r.buyerName, isNotNull,
          reason: 'a named buyer is what makes the chain traceable');
      expect(r.soldToChannel, isNot(SalesChannel.other),
          reason: 'the channel should be specific, not a catch-all');
    }
  });

  test('harvests are spread, with a real cluster rather than one day', () {
    final ampalaya = declarations
        .where((d) => d.cropId == 'ampalaya' && d.status.isActive)
        .map((d) => d.expectedHarvestDate)
        .toList()
      ..sort();

    final spanDays = ampalaya.last.difference(ampalaya.first).inDays;
    expect(spanDays, greaterThan(14),
        reason: 'a glut is a crowded few weeks, not every farmer picking the '
            'same morning');
    expect(spanDays, lessThan(120),
        reason: 'but it should still be a recognisable cluster');
  });
}

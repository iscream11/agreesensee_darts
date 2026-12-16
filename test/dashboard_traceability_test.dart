import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/logic/harvest_sync_engine.dart';
import 'package:agrisense/core/logic/record_scope.dart';
import 'package:agrisense/core/logic/registry_audit.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/core/widgets/common_widgets.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/admin/admin_overview_screen.dart';
import 'package:agrisense/features/cooperative/coop_dashboard_screen.dart';
import 'package:agrisense/features/shared/record_breakdown.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/cooperative.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/demand_signal.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/farm.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every figure a dashboard shows must be a count or sum of records on file,
/// and the list it opens must hold exactly the records behind it.
///
/// The expected values here are computed *independently* — straight from the
/// stored rows with plain filters — and never through the scopes the app
/// counts with, so a wrong rule in a scope cannot also make its own test pass.
void main() {
  late SharedPreferences prefs;
  late LocalCache cache;
  late AgronomyDataset agronomy;
  late MarketDataset market;

  late List<Profile> farmers;
  late List<Profile> staff;
  late List<Farm> farms;
  late List<CropDeclaration> declarations;
  late List<ProductionReport> reports;
  late List<Bagsakan> bagsakans;
  late List<DemandSignal> signals;
  late List<Cooperative> cooperatives;

  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cache = LocalCache(prefs);
    await DemoSeed.ensureSeeded(cache);
    agronomy = AgronomyDataset.fromJson(
      varieties: asset('crop_varieties'),
      stages: asset('crop_growth_stages'),
      schedule: asset('crop_activity_schedule'),
      suitability: asset('barangay_suitability'),
    );
    market = MarketDataset.fromJson(
      agronomics: asset('crop_agronomics'),
      costs: asset('production_costs'),
      prices: asset('market_prices_monthly'),
      demand: asset('demand_baselines'),
    );

    final profiles = cache.readList('profiles').map(Profile.fromMap).toList();
    farmers = profiles.where((p) => p.role == UserRole.farmer).toList();
    staff = profiles.where((p) => p.role != UserRole.farmer).toList();
    farms = cache.readList('farms').map(Farm.fromMap).toList();
    declarations = cache
        .readList('crop_declarations')
        .map(CropDeclaration.fromMap)
        .toList();
    reports = cache
        .readList('production_reports')
        .map(ProductionReport.fromMap)
        .toList();
    bagsakans = cache.readList('bagsakans').map(Bagsakan.fromMap).toList();
    signals = cache
        .readList('demand_signals')
        .map(DemandSignal.fromMap)
        .toList();
    cooperatives = cache
        .readList('cooperatives')
        .map(Cooperative.fromMap)
        .toList();
  });

  // ── Independent predicates (deliberately not the app's scopes) ────────────

  bool isStanding(CropDeclaration d) => d.status == DeclarationStatus.active;

  bool dayIn(DateTime d, DateTime start, DateTime end) {
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  String barangayKey(String? b) {
    final v = (b ?? '').trim();
    return v.isEmpty ? 'Barangay not recorded' : v;
  }

  Set<String> ids(Iterable<CropDeclaration> ds) => {for (final d in ds) d.id};
  Set<String> farmerIdsOf(Iterable<CropDeclaration> ds) => {
    for (final d in ds) d.farmerId,
  };
  double kg(Iterable<CropDeclaration> ds) =>
      ds.fold<double>(0, (s, d) => s + d.expectedYieldKg);

  /// Days a commitment shares with `[start, end]`, both ends counted.
  int overlap(DemandSignal s, DateTime start, DateTime end) {
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final from = day(s.periodStart).isAfter(day(start))
        ? day(s.periodStart)
        : day(start);
    final to = day(s.periodEnd).isBefore(day(end))
        ? day(s.periodEnd)
        : day(end);
    return to.isBefore(from) ? 0 : to.difference(from).inDays + 1;
  }

  Map<String, DemandFigure> recordedDemand(SaturationWindow w) {
    final cropIds = {
      ...CropCatalog.crops.map((c) => c.id),
      ...signals.map((s) => s.cropId),
    };
    return {
      for (final id in cropIds)
        id: DemandFigure.fromSignals(cropId: id, signals: signals, window: w),
    };
  }

  CropDeclaration decl(
    String id, {
    required String farmerId,
    String farmId = 'farm',
    String cropId = 'ampalaya',
    DeclarationStatus status = DeclarationStatus.active,
    DateTime? harvest,
    double kg = 100,
  }) => CropDeclaration(
    id: id,
    farmerId: farmerId,
    farmId: farmId,
    cropId: cropId,
    variety: '',
    areaHa: 0.05,
    plantingDate: DateTime(2026, 1, 1),
    expectedHarvestDate: harvest ?? DateTime(2026, 3, 15),
    expectedYieldKg: kg,
    barangay: 'Igpaho',
    status: status,
  );

  // ── Counting rules ────────────────────────────────────────────────────────

  group('Counting rules', () {
    test('a farmer with two plantings is one farmer and two declarations', () {
      final list = [
        decl('a', farmerId: 'f1', farmId: 'farm-1'),
        decl('b', farmerId: 'f1', farmId: 'farm-2'),
        decl('c', farmerId: 'f2', farmId: 'farm-3'),
        decl('d', farmerId: 'f3', status: DeclarationStatus.cancelled),
        decl('e', farmerId: 'f4', status: DeclarationStatus.harvested),
        decl('f', farmerId: 'f5', cropId: 'okra'),
      ];
      const scope = DeclarationScope.standing(cropId: 'ampalaya');
      final tally = scope.tally(list);

      expect(tally.farmerCount, 2);
      expect(tally.declarationCount, 3);
      expect(tally.farmCount, 3);
      expect(tally.byFarmer['f1']!.map((d) => d.id), ['a', 'b']);
      expect(tally.expectedYieldKg, 300);

      // Cancelled and harvested ampalaya is reported as not counted, and the
      // counted plus the not counted are every ampalaya record.
      final excluded = scope.excluded(list);
      expect(excluded.byStatus[DeclarationStatus.cancelled], 1);
      expect(excluded.byStatus[DeclarationStatus.harvested], 1);
      expect(
        tally.declarationCount + excluded.total,
        list.where((d) => d.cropId == 'ampalaya').length,
      );
      expect(tally.declarations.map((d) => d.id), isNot(contains('d')));
    });

    test(
      'a harvest window counts both of its end days, and next(n) is n days',
      () {
        final w = SaturationWindow.next(90, from: DateTime(2026, 1, 1, 15, 30));
        expect(w.days, 90);
        expect(w.start, DateTime(2026, 1, 1));
        expect(w.end, DateTime(2026, 3, 31));
        expect(w.contains(DateTime(2026, 1, 1)), isTrue);
        expect(w.contains(DateTime(2026, 3, 31, 23)), isTrue);
        expect(w.contains(DateTime(2025, 12, 31)), isFalse);
        expect(w.contains(DateTime(2026, 4, 1)), isFalse);
        expect(SaturationWindow.week(DateTime(2026, 3, 2)).days, 7);
      },
    );

    test('recorded demand is pro-rated by the days inside the window', () {
      final w = SaturationWindow.next(30, from: DateTime(2026, 1, 1));
      DemandSignal signal(
        String id,
        String crop,
        DateTime start,
        DateTime end,
        double tons,
      ) => DemandSignal(
        id: id,
        cooperativeId: 'coop',
        cropId: crop,
        periodStart: start,
        periodEnd: end,
        demandTons: tons,
        buyerType: BuyerType.institutional,
      );
      final list = [
        // 30 days, 15 of them (Jan 16–30) in the window: half counts.
        signal(
          'half',
          'ampalaya',
          DateTime(2026, 1, 16),
          DateTime(2026, 2, 14),
          30,
        ),
        // Wholly inside: counts in full.
        signal(
          'full',
          'ampalaya',
          DateTime(2026, 1, 5),
          DateTime(2026, 1, 9),
          2,
        ),
        signal(
          'after',
          'ampalaya',
          DateTime(2026, 3, 1),
          DateTime(2026, 3, 31),
          50,
        ),
        signal(
          'other-crop',
          'okra',
          DateTime(2026, 1, 1),
          DateTime(2026, 1, 30),
          9,
        ),
      ];
      final figure = DemandFigure.fromSignals(
        cropId: 'ampalaya',
        signals: list,
        window: w,
      );
      expect(figure.isRecorded, isTrue);
      expect(figure.shares.map((s) => s.signal.id).toSet(), {'half', 'full'});
      expect(figure.tons, closeTo(15 + 2, 1e-9));
      expect(
        figure.tons,
        closeTo(
          figure.shares.fold<double>(0, (s, x) => s + x.countedTons),
          1e-9,
        ),
      );

      final none = DemandFigure.fromSignals(
        cropId: 'tomato',
        signals: list,
        window: w,
      );
      expect(none.isRecorded, isFalse);
      expect(none.tons, 0);
    });

    test('a crop with no recorded demand is not rated — nothing stands in', () {
      final w = SaturationWindow.next(90, from: DateTime(2026, 3, 1));
      final r = SaturationEngine.forCrop(
        cropId: 'ampalaya',
        declarations: [decl('a', farmerId: 'f1')],
        window: w,
      );
      expect(r.contributingDeclarations, 1);
      expect(r.isRated, isFalse);
      expect(r.index, isNull);
      expect(r.level, isNull);
      expect(r.surplusTons, isNull);
      expect(r.demandTons, 0);
      expect(r.demandSource, DemandSource.notRecorded);
    });
  });

  // ── The seeded records ────────────────────────────────────────────────────

  group('Figures computed from the stored records', () {
    test('each crop\'s supply is exactly its standing plantings in the window, '
        'and its demand exactly the overlapping demand records', () {
      final w = SaturationWindow.next(SaturationEngine.defaultWindowDays);
      final results = SaturationEngine.forAllCrops(
        declarations,
        demand: recordedDemand(w),
        window: w,
      );

      // Every crop with a planting on record has a row.
      expect(
        results.map((r) => r.cropId).toSet(),
        containsAll(declarations.map((d) => d.cropId).toSet()),
      );

      for (final r in results) {
        final expected = declarations.where(
          (d) =>
              d.cropId == r.cropId &&
              isStanding(d) &&
              dayIn(d.expectedHarvestDate, w.start, w.end),
        );
        expect(
          ids(r.supply.declarations),
          ids(expected),
          reason: '${r.cropId}: the drill-down rows are the counted rows',
        );
        expect(r.contributingDeclarations, expected.length);
        expect(
          r.farmerCount,
          farmerIdsOf(expected).length,
          reason: '${r.cropId}: farmers are counted once each',
        );
        expect(r.expectedSupplyTons, closeTo(kg(expected) / 1000, 1e-9));

        final overlapping = signals
            .where(
              (s) => s.cropId == r.cropId && overlap(s, w.start, w.end) > 0,
            )
            .toList();
        expect(r.demand.shares.map((s) => s.signal.id).toSet(), {
          for (final s in overlapping) s.id,
        });
        final expectedTons = overlapping.fold<double>(
          0,
          (t, s) =>
              t + s.demandTons * overlap(s, w.start, w.end) / s.durationDays,
        );
        expect(r.demandTons, closeTo(expectedTons, 1e-9));
        expect(
          r.isRated,
          expectedTons > 0,
          reason: '${r.cropId}: rated only against recorded demand',
        );
        if (!r.isRated) {
          expect(r.index, isNull);
          expect(r.level, isNull);
        }
      }
    });

    test('with no demand on record no crop is rated', () {
      final results = SaturationEngine.forAllCrops(
        declarations,
        window: SaturationWindow.next(SaturationEngine.defaultWindowDays),
      );
      for (final r in results) {
        expect(r.isRated, isFalse, reason: r.cropId);
        expect(r.level, isNull, reason: r.cropId);
      }
    });

    test('registry totals equal independent counts of the stored records', () {
      final s = RegistryAudit.summarize(
        farmers: farmers,
        staff: staff,
        farms: farms,
        declarations: declarations,
        reports: reports,
        bagsakans: bagsakans,
      );
      final active = declarations.where(isStanding).toList();
      final owners = {for (final f in farms) f.ownerId};

      expect(s.farmerCount, farmers.length);
      for (final v in AccountVerification.values) {
        expect(
          s.verification(v),
          farmers.where((f) => f.verification == v).length,
          reason: v.name,
        );
      }
      expect(
        s.farmersWithoutFarm,
        farmers.where((f) => !owners.contains(f.id)).length,
      );
      expect(s.farmCount, farms.length);
      expect(
        s.farmAreaHa,
        closeTo(farms.fold<double>(0, (a, f) => a + f.totalAreaHa), 1e-9),
      );
      expect(s.declarationCount, declarations.length);
      for (final st in DeclarationStatus.values) {
        expect(
          s.status(st),
          declarations.where((d) => d.status == st).length,
          reason: st.name,
        );
      }
      expect(s.activeDeclarations, active.length);
      expect(s.activeFarmerCount, farmerIdsOf(active).length);
      expect(
        s.activeAreaHa,
        closeTo(active.fold<double>(0, (a, d) => a + d.areaHa), 1e-9),
      );
      expect(s.activeExpectedYieldKg, closeTo(kg(active), 1e-9));
      expect(
        s.declarationsEncodedByStaff,
        declarations.where((d) => d.recordedBy != null).length,
      );
      expect(s.harvestReportCount, reports.length);
      expect(
        s.harvestedKg,
        closeTo(reports.fold<double>(0, (a, r) => a + r.actualYieldKg), 1e-9),
      );
    });

    test('each barangay row is the records its cells open', () {
      final s = RegistryAudit.summarize(
        farmers: farmers,
        staff: staff,
        farms: farms,
        declarations: declarations,
        reports: reports,
        bagsakans: bagsakans,
      );
      var farmerSum = 0, farmSum = 0, plantingSum = 0;
      for (final row in s.byBarangay) {
        final b = row.barangay;
        final rawFarmers = farmers
            .where((f) => barangayKey(f.barangay) == b)
            .toList();
        final rawFarms = farms.where((f) => barangayKey(f.barangay) == b);
        final rawActive = declarations
            .where((d) => isStanding(d) && barangayKey(d.barangay) == b)
            .toList();

        expect(row.farmers, rawFarmers.length, reason: b);
        expect(
          BarangayRollup.farmerScope(b).select(farmers).map((f) => f.id),
          unorderedEquals(rawFarmers.map((f) => f.id)),
          reason: '$b: Farmers cell',
        );
        expect(
          row.verifiedFarmers,
          rawFarmers
              .where((f) => f.verification == AccountVerification.verified)
              .length,
          reason: b,
        );
        expect(
          BarangayRollup.verifiedScope(b).select(farmers).length,
          row.verifiedFarmers,
          reason: '$b: Verified cell',
        );
        expect(row.farms, rawFarms.length, reason: b);
        expect(
          BarangayRollup.farmScope(b).select(farms).length,
          row.farms,
          reason: '$b: Farms cell',
        );

        final cell = BarangayRollup.standingScope(b).tally(declarations);
        expect(
          ids(cell.declarations),
          ids(rawActive),
          reason: '$b: Active plantings cell',
        );
        expect(row.activePlantings, rawActive.length, reason: b);
        expect(row.activeFarmers, farmerIdsOf(rawActive).length, reason: b);
        expect(row.activeExpectedYieldKg, closeTo(kg(rawActive), 1e-9));

        farmerSum += row.farmers;
        farmSum += row.farms;
        plantingSum += row.activePlantings;
      }
      // Every record lands in exactly one barangay row.
      expect(farmerSum, farmers.length);
      expect(farmSum, farms.length);
      expect(plantingSum, declarations.where(isStanding).length);
    });

    test('harvest peaks list exactly the plantings they count', () {
      final now = DateTime.now();
      final thisWeek = HarvestSyncEngine.weekStart(now);
      final peaks = HarvestSyncEngine.peaks(declarations, from: now);
      var counted = 0;
      for (final p in peaks) {
        final raw = declarations.where(
          (d) =>
              d.cropId == p.cropId &&
              isStanding(d) &&
              dayIn(
                d.expectedHarvestDate,
                p.weekStart,
                DateTime(
                  p.weekStart.year,
                  p.weekStart.month,
                  p.weekStart.day + 6,
                ),
              ),
        );
        expect(
          ids(p.supply.declarations),
          ids(raw),
          reason: '${p.cropId} ${p.weekLabel}',
        );
        expect(ids(p.scope.select(declarations)), ids(raw));
        expect(p.farmerCount, farmerIdsOf(raw).length);
        expect(
          p.isCongested,
          farmerIdsOf(raw).length >= AppConstants.harvestCongestionThreshold,
        );
        expect(
          p.endedBefore(now),
          isFalse,
          reason: 'a week already over is not upcoming',
        );
        counted += p.supply.declarationCount;
      }
      // Each standing planting from this week on is in exactly one peak.
      expect(
        counted,
        declarations
            .where(
              (d) =>
                  isStanding(d) &&
                  !DateTime(
                    d.expectedHarvestDate.year,
                    d.expectedHarvestDate.month,
                    d.expectedHarvestDate.day,
                  ).isBefore(thisWeek),
            )
            .length,
      );
    });

    test('heat-map cells are their plantings and their month\'s demand', () {
      final now = DateTime.now();
      final matrix = SaturationEngine.monthlyMatrix(
        declarations: declarations,
        demandFor: (cropId, month) => DemandFigure.fromSignals(
          cropId: cropId,
          signals: signals,
          window: month,
        ),
        from: now,
      );
      for (final cropId in matrix.cropIds) {
        for (final m in matrix.months) {
          final cell = matrix.at(cropId, m)!;
          final last = DateTime(m.year, m.month + 1, 0);
          final raw = declarations.where(
            (d) =>
                d.cropId == cropId &&
                isStanding(d) &&
                dayIn(d.expectedHarvestDate, m, last),
          );
          expect(
            ids(cell.supply.declarations),
            ids(raw),
            reason: '$cropId ${m.year}-${m.month}',
          );
          expect(
            cell.isRated,
            signals.any(
              (s) =>
                  s.cropId == cropId &&
                  s.demandTons > 0 &&
                  overlap(s, m, last) > 0,
            ),
            reason: '$cropId ${m.year}-${m.month}',
          );
        }
      }
    });

    test('cooperative members are the accounts that name the cooperative', () {
      final coop = cooperatives.singleWhere((c) => c.id == DemoSeed.coopId);
      final raw = farmers
          .where((f) => f.cooperativeId == DemoSeed.coopId)
          .toList();
      final scope = FarmerScope(cooperativeId: coop.id);
      expect(
        scope.select(farmers).map((f) => f.id),
        unorderedEquals(raw.map((f) => f.id)),
      );
      expect(
        coop.memberCount,
        raw.length,
        reason: 'the stored member_count agrees with the accounts',
      );

      final memberIds = {for (final f in raw) f.id};
      final standing = declarations.where(
        (d) => isStanding(d) && memberIds.contains(d.farmerId),
      );
      final tally = DeclarationScope.standing(
        farmerIds: memberIds,
      ).tally(declarations);
      expect(ids(tally.declarations), ids(standing));
      expect(tally.farmerCount, farmerIdsOf(standing).length);
    });
  });

  // ── Drill-down screens ────────────────────────────────────────────────────

  group('Drill-down screens', () {
    Widget wrap(Widget child, {List<Override> overrides = const []}) =>
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            agronomyDatasetProvider.overrideWithValue(agronomy),
            marketDatasetProvider.overrideWithValue(market),
            ...overrides,
          ],
          child: MaterialApp(theme: AppTheme.light(), home: child),
        );

    /// A viewport tall enough that every row of a list is built.
    void tallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1000, 60000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    /// The ids in every on-screen `ValueKey('<prefix><id>')`.
    Set<String> keyed(WidgetTester tester, String prefix) => {
      for (final w in tester.allWidgets)
        if (w.key case final ValueKey<String> k when k.value.startsWith(prefix))
          k.value.substring(prefix.length),
    };

    String tileValue(WidgetTester tester, String key) {
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data)
          .toList();
      return texts.first!;
    }

    testWidgets('cooperative "members with standing crops" opens exactly those '
        'members and their plantings', (tester) async {
      tallView(tester);
      await cache.writeObject('session_profile_id', {'id': DemoSeed.mariaId});

      final memberIds = {
        for (final f in farmers)
          if (f.cooperativeId == DemoSeed.coopId) f.id,
      };
      final standing = declarations
          .where((d) => isStanding(d) && memberIds.contains(d.farmerId))
          .toList();

      await tester.pumpWidget(wrap(const CoopDashboardScreen()));
      await tester.pumpAndSettle();

      expect(
        tileValue(tester, 'coop-tile-members'),
        '${farmerIdsOf(standing).length}',
      );

      await tester.tap(find.byKey(const ValueKey('coop-tile-members')));
      await tester.pumpAndSettle();
      expect(find.byType(DeclarationBreakdownScreen), findsOneWidget);
      expect(
        tileValue(tester, 'breakdown-farmers'),
        '${farmerIdsOf(standing).length}',
      );
      expect(tileValue(tester, 'breakdown-declarations'), '${standing.length}');
      expect(keyed(tester, 'breakdown-farmer-'), farmerIdsOf(standing));
      expect(keyed(tester, 'breakdown-decl-'), ids(standing));
    });

    testWidgets(
      'the cooperative\'s expected-harvest tile opens the plantings it sums',
      (tester) async {
        tallView(tester);
        await cache.writeObject('session_profile_id', {'id': DemoSeed.mariaId});
        final w = SaturationWindow.next(SaturationEngine.defaultWindowDays);
        final inWindow = declarations
            .where(
              (d) =>
                  isStanding(d) && dayIn(d.expectedHarvestDate, w.start, w.end),
            )
            .toList();

        await tester.pumpWidget(wrap(const CoopDashboardScreen()));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('coop-tile-supply')));
        await tester.pumpAndSettle();

        expect(keyed(tester, 'breakdown-decl-'), ids(inWindow));
        expect(keyed(tester, 'breakdown-farmer-'), farmerIdsOf(inWindow));
      },
    );

    testWidgets(
      'a crop\'s saturation breakdown lists exactly its supply and demand '
      'records',
      (tester) async {
        tallView(tester);
        await cache.writeObject('session_profile_id', {'id': DemoSeed.maoId});
        final w = SaturationWindow.next(SaturationEngine.defaultWindowDays);
        const cropId = 'ampalaya';
        final supply = declarations.where(
          (d) =>
              d.cropId == cropId &&
              isStanding(d) &&
              dayIn(d.expectedHarvestDate, w.start, w.end),
        );
        final demand = signals.where(
          (s) => s.cropId == cropId && overlap(s, w.start, w.end) > 0,
        );

        await tester.pumpWidget(
          wrap(const SaturationBreakdownScreen(cropId: cropId)),
        );
        await tester.pumpAndSettle();

        expect(keyed(tester, 'breakdown-decl-'), ids(supply));
        expect(keyed(tester, 'breakdown-farmer-'), farmerIdsOf(supply));
        expect(keyed(tester, 'breakdown-demand-'), {
          for (final s in demand) s.id,
        });
      },
    );

    testWidgets(
      '"not rated" lists exactly the crops with no demand on record',
      (tester) async {
        tallView(tester);
        await cache.writeObject('session_profile_id', {'id': DemoSeed.mariaId});
        final w = SaturationWindow.next(SaturationEngine.defaultWindowDays);
        final allCrops = {
          ...CropCatalog.crops.map((c) => c.id),
          ...declarations.map((d) => d.cropId),
          ...signals.map((s) => s.cropId),
          ...bagsakans.expand((b) => b.cropDemandTons.keys),
        };
        // Rated: a cooperative declared demand in the window, or, failing
        // that, a bagsakan recorded some (the rule the app resolves by).
        final rated = {
          for (final id in allCrops)
            if (DemandFigure.resolve(
              cropId: id,
              signals: signals,
              bagsakans: bagsakans,
              window: w,
            ).isRecorded)
              id,
        };

        await tester.pumpWidget(
          wrap(
            const SaturationListScreen(
              kind: SaturationListKind.notRated,
              identity: FarmerIdentity.named,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(keyed(tester, 'saturation-row-'), allCrops.difference(rated));
      },
    );

    testWidgets(
      'the MAO\'s active-plantings tile opens the plantings it counts',
      (tester) async {
        tallView(tester);
        await cache.writeObject('session_profile_id', {'id': DemoSeed.maoId});
        final active = declarations.where(isStanding).toList();

        await tester.pumpWidget(wrap(const AdminOverviewScreen()));
        await tester.pumpAndSettle();
        expect(
          tileValue(tester, 'registry-tile-plantings'),
          '${active.length}',
        );

        await tester.tap(find.byKey(const ValueKey('registry-tile-plantings')));
        await tester.pumpAndSettle();
        expect(keyed(tester, 'breakdown-decl-'), ids(active));
        expect(keyed(tester, 'breakdown-farmer-'), farmerIdsOf(active));
      },
    );

    testWidgets('a farmer sees other farmers anonymised, and themself as You', (
      tester,
    ) async {
      tallView(tester);
      await cache.writeObject('session_profile_id', {'id': DemoSeed.juanId});
      const scope = DeclarationScope.standing();
      final standing = declarations.where(isStanding).toList();
      expect(
        farmerIdsOf(standing),
        contains(DemoSeed.juanId),
        reason: 'the seed gives Juan a standing planting',
      );

      await tester.pumpWidget(
        wrap(
          DeclarationBreakdownScreen(
            title: 'Standing plantings',
            scope: scope,
            identity: FarmerIdentity.anonymous,
            viewerFarmerId: DemoSeed.juanId,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(keyed(tester, 'breakdown-decl-'), ids(standing));
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Farmer 1'), findsOneWidget);
      for (final f in farmers.where((f) => f.id != DemoSeed.juanId)) {
        expect(
          find.textContaining(f.fullName),
          findsNothing,
          reason: 'another farmer\'s name must not reach a farmer',
        );
      }
    });

    testWidgets('a scope that matches nothing shows an empty state and zeros', (
      tester,
    ) async {
      tallView(tester);
      await tester.pumpWidget(
        wrap(
          const DeclarationBreakdownScreen(
            title: 'Nothing',
            scope: DeclarationScope.standing(cropId: 'no-such-crop'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(EmptyState), findsOneWidget);
      expect(tileValue(tester, 'breakdown-farmers'), '0');
      expect(tileValue(tester, 'breakdown-declarations'), '0');
      expect(keyed(tester, 'breakdown-decl-'), isEmpty);
    });

    testWidgets('a failed read shows the error, never figures', (tester) async {
      tallView(tester);
      final failing = allDeclarationsProvider.overrideWith(
        (ref) async => throw StateError('offline'),
      );

      for (final identity in FarmerIdentity.values) {
        await tester.pumpWidget(
          wrap(
            DeclarationBreakdownScreen(
              title: 'Plantings',
              scope: const DeclarationScope.standing(),
              identity: identity,
            ),
            overrides: [failing],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ErrorRetry), findsOneWidget, reason: identity.name);
        expect(find.byKey(const ValueKey('breakdown-farmers')), findsNothing);
        expect(find.byKey(const ValueKey('breakdown-total')), findsNothing);
        expect(keyed(tester, 'breakdown-decl-'), isEmpty);
      }
    });

    testWidgets('while records load, a spinner shows and no figure does', (
      tester,
    ) async {
      tallView(tester);
      final pending = Completer<List<CropDeclaration>>();
      await tester.pumpWidget(
        wrap(
          const DeclarationBreakdownScreen(
            title: 'Plantings',
            scope: DeclarationScope.standing(),
            identity: FarmerIdentity.anonymous,
          ),
          overrides: [
            allDeclarationsProvider.overrideWith((ref) => pending.future),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const ValueKey('breakdown-farmers')), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
    });
  });
}

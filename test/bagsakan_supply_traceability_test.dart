import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/admin/admin_farmer_detail_screen.dart';
import 'package:agrisense/features/admin/admin_overview_screen.dart';
import 'package:agrisense/features/shared/bagsakan_supply_widgets.dart';
import 'package:agrisense/features/technician/tech_dashboard_screen.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What a technician or the MAO reads on a bagsakan crop chip must be the sum
/// of the farmers listed behind it, and both portals must read the same
/// figure from the same records.
void main() {
  late SharedPreferences prefs;
  late LocalCache cache;
  late AgronomyDataset agronomy;
  late MarketDataset market;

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
  });

  // A fresh container per portal, so neither reads the other's cached state.
  Widget wrap(Widget child) => ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          agronomyDatasetProvider.overrideWithValue(agronomy),
          marketDatasetProvider.overrideWithValue(market),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: child),
      );

  /// Tubungan ampalaya, computed straight from the stored records.
  BagsakanCropSupply engineFigure() {
    final farmers = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .where((p) => p.role == UserRole.farmer);
    return SaturationEngine.forBagsakans(
      bagsakans: cache.readList('bagsakans').map(Bagsakan.fromMap).toList(),
      declarations: cache
          .readList('crop_declarations')
          .map(CropDeclaration.fromMap)
          .toList(),
      reports: cache
          .readList('production_reports')
          .map(ProductionReport.fromMap)
          .toList(),
      profilesById: {for (final f in farmers) f.id: f},
      window: SaturationWindow.next(SaturationEngine.defaultWindowDays),
    )
        .firstWhere((s) => s.bagsakan.id == DemoSeed.bagsakanTubunganId)
        .forCrop('ampalaya')!;
  }

  const chipKey = ValueKey('supply-chip-bagsakan-tubungan-ampalaya');

  Future<String> chipLabel(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.byKey(chipKey), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    return tester
        .widget<Text>(find
            .descendant(of: find.byKey(chipKey), matching: find.byType(Text))
            .first)
        .data!;
  }

  testWidgets(
      'the MAO overview shows the technician\'s figure, and the farmers '
      'behind it add up to it', (tester) async {
    tester.view.physicalSize = const Size(824, 4800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final expected = engineFigure();
    expect(expected.level, SaturationLevel.high);

    // Technician dashboard.
    await cache.writeObject('session_profile_id', {'id': DemoSeed.technicianId});
    await tester.pumpWidget(wrap(const TechDashboardScreen()));
    await tester.pumpAndSettle();
    final technicianLabel = await chipLabel(tester);

    // MAO overview.
    await cache.writeObject('session_profile_id', {'id': DemoSeed.maoId});
    await tester.pumpWidget(wrap(const AdminOverviewScreen()));
    await tester.pumpAndSettle();
    final maoLabel = await chipLabel(tester);

    expect(maoLabel, technicianLabel);
    expect(maoLabel, bagsakanCropLabel(expected));

    // Open the chip: Tubungan's breakdown, ampalaya first and expanded.
    await tester.tap(find.byKey(chipKey));
    await tester.pumpAndSettle();
    expect(find.byType(BagsakanSupplyDetailScreen), findsOneWidget);
    expect(find.text('Tubungan Municipal Bagsakan'), findsWidgets);

    // One row per planting, each under a tonne, summing to the chip.
    final amount = RegExp(r'^[\d,]+ kg$');
    var rowsKg = 0;
    final farmers = <String>{};
    for (final x in expected.contributions) {
      final row = find.byKey(ValueKey('supply-row-${x.declaration.id}'));
      await tester.scrollUntilVisible(row, 200,
          scrollable: find.byType(Scrollable).first);
      final text = tester
          .widgetList<Text>(
              find.descendant(of: row, matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .firstWhere(amount.hasMatch);
      final kg = int.parse(text.replaceAll(RegExp(r'[^0-9]'), ''));
      expect(kg, lessThan(1000), reason: '${x.declaration.id}: $text');
      rowsKg += kg;
      farmers.add(x.farmerId);
    }
    expect(rowsKg, (expected.expectedSupplyTons * 1000).round());
    expect(farmers.length, expected.farmerCount);
    expect(
      find.text('Total from ${expected.farmerCount} farmers'),
      findsOneWidget,
    );

    // A row opens that farmer's MAO record.
    final first = expected.contributions.first;
    final firstRow = find.byKey(ValueKey('supply-row-${first.declaration.id}'));
    await tester.scrollUntilVisible(firstRow, -200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(firstRow);
    await tester.pumpAndSettle();
    final detail =
        tester.widget<AdminFarmerDetailScreen>(find.byType(AdminFarmerDetailScreen));
    expect(detail.farmerId, first.farmerId);
    expect(tester.takeException(), isNull);
  });
}

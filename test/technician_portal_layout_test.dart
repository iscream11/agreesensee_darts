import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/farmer/dashboard_screen.dart';
import 'package:agrisense/features/farmer/declaration_form_screen.dart';
import 'package:agrisense/features/farmer/market_outlook_tab.dart';
import 'package:agrisense/features/technician/tech_bagsakan_screen.dart';
import 'package:agrisense/features/technician/tech_dashboard_screen.dart';
import 'package:agrisense/features/technician/tech_farmers_screen.dart';
import 'package:agrisense/features/technician/tech_profile_screen.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late AgronomyDataset agronomy;
  late MarketDataset market;

  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    final cache = LocalCache(prefs);
    await DemoSeed.ensureSeeded(cache);
    await cache.writeObject('session_profile_id', {'id': DemoSeed.technicianId});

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

  Widget wrap(Widget child) => ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          agronomyDatasetProvider.overrideWithValue(agronomy),
          marketDatasetProvider.overrideWithValue(market),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: child,
        ),
      );

  testWidgets('TechDashboardScreen renders without overflow on 320dp screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(const TechDashboardScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'TechFarmersScreen and sheets render without overflow on 320dp screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(const TechFarmersScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Register Farmer'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.byType(TechFarmersScreen))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Record Gn Bagsak').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'TechBagsakanScreen and form sheet render without overflow on 320dp screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(const TechBagsakanScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Add Bagsakan'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('TechProfileScreen renders without overflow on 320dp screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(const TechProfileScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'FarmerDashboardScreen and DeclarationFormScreen render Bagsakan cards without overflow on 320dp screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final cache = LocalCache(prefs);
    await cache.writeObject('session_profile_id', {'id': DemoSeed.juanId});

    await tester.pumpWidget(wrap(const FarmerDashboardScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The expected-bagsakan panel lives in Advisory → Market Outlook.
    await tester.pumpWidget(
        wrap(const Scaffold(body: MarketOutlookTab())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Your Expected Bagsakan'), findsWidgets);

    await tester.pumpWidget(wrap(const DeclarationFormScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
        find.text('Expected Bagsakan (next harvest drop-off)'), findsOneWidget);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/farmer/advisory_screen.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  testWidgets(
    'the recommendation bar shows the crop\'s real saturation, not an '
    'inverted score called "Low saturation"',
    (tester) async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await DemoSeed.ensureSeeded(LocalCache(prefs));
      LocalCache(
        prefs,
      ).writeObject('session_profile_id', {'id': DemoSeed.juanId});
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          agronomyDatasetProvider.overrideWithValue(
            AgronomyDataset.fromJson(
              varieties: asset('crop_varieties'),
              stages: asset('crop_growth_stages'),
              schedule: asset('crop_activity_schedule'),
              suitability: asset('barangay_suitability'),
            ),
          ),
          marketDatasetProvider.overrideWithValue(
            MarketDataset.fromJson(
              agronomics: asset('crop_agronomics'),
              costs: asset('production_costs'),
              prices: asset('market_prices_monthly'),
              demand: asset('demand_baselines'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(authControllerProvider);

      tester.view.physicalSize = const Size(700, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final recs = (await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return container.read(recommendationsProvider.future);
      }))!;
      final top = recs.first;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const AdvisoryScreen(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Low saturation'), findsNothing);
      expect(find.text('Saturation'), findsWidgets);

      final index = top.saturation.index;
      final expected = index == null
          ? 'Not rated'
          : '${(index * 100).round()}%';
      expect(
        find.text(expected),
        findsWidgets,
        reason: '${top.crop.name} saturation is ${top.saturation.index}',
      );
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/config/demo_accounts.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/auth/login_screen.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  late SharedPreferences prefs;
  late ProviderContainer container;

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await DemoSeed.ensureSeeded(LocalCache(prefs));
    container = ProviderContainer(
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
  });

  Future<void> openLogin(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.light(), home: const LoginScreen()),
      ),
    );
    await tester.pump();
  }

  group('quick demo sign-in', () {
    testWidgets('one tap signs in as the demo farmer', (tester) async {
      await openLogin(tester);
      await tester.tap(find.byKey(const Key('quick-demo-farmer')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      final me = container.read(currentProfileProvider);
      expect(me?.role, UserRole.farmer);
      expect(me?.email, DemoAccounts.farmer.offlineEmail);
    });

    testWidgets('one tap signs in as the demo technician', (tester) async {
      await openLogin(tester);
      await tester.tap(find.byKey(const Key('quick-demo-technician')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      final me = container.read(currentProfileProvider);
      expect(me?.role, UserRole.technician);
      expect(me?.email, DemoAccounts.technician.offlineEmail);
    });
  });

  test('a live project uses the seed accounts and password', () {
    expect(DemoAccounts.technician.email(live: true), 'tech@agrisense.ph');
    expect(DemoAccounts.farmer.email(live: true), 'farmer@agrisense.ph');
    expect(DemoAccounts.password(live: true), 'AgriSense123!');
    expect(
      DemoAccounts.technician.email(live: false),
      'technician@agrisense.ph',
    );
  });

  test('buttons show in demo mode, and live only when opted in', () {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    expect(AppConfig.quickDemoLogin, isTrue);

    AppConfig.hydrateFromEnv(url: 'https://x.supabase.co', anonKey: 'key');
    AppConfig.hydrateQuickLogin(null);
    expect(AppConfig.quickDemoLogin, isFalse);
    AppConfig.hydrateQuickLogin('true');
    expect(AppConfig.quickDemoLogin, isTrue);

    AppConfig.hydrateQuickLogin(null);
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/core/router/app_router.dart';
import 'package:agrisense/features/auth/login_screen.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/repositories/auth_repository.dart';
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
        authRepositoryProvider.overrideWithValue(_SlowFailingAuth(prefs)),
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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets(
    'a failed sign-in stays on the form, says why, and keeps the email',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: container.read(routerProvider),
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(LoginScreen), findsOneWidget);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'nobody@agrisense.ph');
      await tester.enterText(fields.at(1), 'secret123');
      await tester.tap(find.text('Sign In'));
      await settle(tester);

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Invalid email or password.'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
        'nobody@agrisense.ph',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

/// Answers a sign-in the way the live service does: after a round trip, and
/// here always with wrong credentials.
class _SlowFailingAuth extends AuthRepository {
  _SlowFailingAuth(SharedPreferences prefs)
    : super(client: null, cache: LocalCache(prefs));

  @override
  Future<Profile> signIn({
    required String email,
    required String password,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    throw const AuthFailure('Invalid email or password.');
  }
}

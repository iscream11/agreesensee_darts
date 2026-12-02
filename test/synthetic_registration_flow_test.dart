import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/core/utils/rsbsa.dart';
import 'package:agrisense/core/widgets/metric_tile.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/admin/admin_farmers_screen.dart';
import 'package:agrisense/features/admin/admin_overview_screen.dart';
import 'package:agrisense/features/technician/tech_dashboard_screen.dart';
import 'package:agrisense/features/technician/tech_farmers_screen.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/farm.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// End to end, in offline demo mode: a technician looks up a SYNTHETIC test
/// RSBSA number, the registration form is filled from it, the farmer is
/// registered, and the MAO portal shows the same farmer, farm, verification
/// and totals as the Technician portal — because both read the same records.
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

  /// A fresh app scope signed in as [profileId], reading the shared store.
  Future<Widget> signedInAs(String profileId, Widget child) async {
    await cache.writeObject('session_profile_id', {'id': profileId});
    return ProviderScope(
      key: UniqueKey(),
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        agronomyDatasetProvider.overrideWithValue(agronomy),
        marketDatasetProvider.overrideWithValue(market),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: child),
    );
  }

  String fieldText(WidgetTester tester, String key) => tester
      .widget<EditableText>(find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      ))
      .controller
      .text;

  Finder metric(String label, String value) => find.descendant(
        of: find.widgetWithText(MetricTile, label),
        matching: find.text(value),
      );

  testWidgets(
      'synthetic RSBSA lookup fills the technician form; the registered farmer '
      'and totals match in the Technician and MAO portals', (tester) async {
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // ── Technician: look up a synthetic number ──────────────────────────────
    await tester.pumpWidget(
        await signedInAs(DemoSeed.technicianId, const TechFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register Farmer'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('tech-rsbsa-field')), '999999001000001');
    await tester.tap(find.byKey(const ValueKey('tech-rsbsa-search')));
    await tester.pumpAndSettle();

    // Labelled as synthetic, never as an MAO record.
    expect(find.text(Rsbsa.syntheticLabel), findsOneWidget);
    expect(find.textContaining('Found in RSBSA registry'), findsNothing);

    // Every field the record has is filled in, exactly as recorded.
    expect(fieldText(tester, 'tech-rsbsa-field'), '99-99-99-001-000001');
    expect(fieldText(tester, 'tech-first-name'), 'Ana');
    expect(fieldText(tester, 'tech-last-name'), 'Halimbawa');
    expect(fieldText(tester, 'tech-contact'), '0900 000 0001');
    expect(fieldText(tester, 'tech-farm-area'), '1.25');
    expect(fieldText(tester, 'tech-email'), 'ana.halimbawa@agrisense.ph');
    expect(
      find.descendant(
          of: find.byKey(const ValueKey('tech-barangay-1')),
          matching: find.text('Igpaho')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: find.byKey(const ValueKey('tech-farm-barangay-1')),
          matching: find.text('Igpaho')),
      findsOneWidget,
    );
    expect(find.textContaining('Will be saved as Verified'), findsOneWidget);

    // The password is never pre-filled; the technician sets it.
    expect(fieldText(tester, 'tech-password'), isEmpty);
    await tester.enterText(
        find.byKey(const ValueKey('tech-password')), 'secret123');
    final submit = find.byKey(const ValueKey('tech-register-submit'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.textContaining('Registered Ana Halimbawa'), findsOneWidget);

    // ── What was stored ─────────────────────────────────────────────────────
    final matches = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .where((p) => Rsbsa.normalize(p.rsbsaNumber) == '999999001000001')
        .toList();
    expect(matches, hasLength(1), reason: 'exactly one account per number');
    final ana = matches.single;
    expect(ana.role, UserRole.farmer);
    expect(ana.firstName, 'Ana');
    expect(ana.middleName, 'Santos');
    expect(ana.lastName, 'Halimbawa');
    expect(ana.contactNumber, '0900 000 0001');
    expect(ana.barangay, 'Igpaho');
    expect(ana.verification, AccountVerification.verified);
    expect(ana.verifiedBy, DemoSeed.technicianId);
    expect(ana.verifiedAt, isNotNull);
    expect(ana.cooperativeId, isNull);
    expect(ana.defaultBagsakanId, isNull);

    final anaFarms = cache
        .readList('farms')
        .map(Farm.fromMap)
        .where((f) => f.ownerId == ana.id)
        .toList();
    expect(anaFarms, hasLength(1));
    expect(anaFarms.single.barangay, 'Igpaho');
    expect(anaFarms.single.totalAreaHa, 1.25);
    expect(anaFarms.single.soilType, isNull);

    // Technician roster: searchable by number, number marked as test data.
    await tester.enterText(find.byType(TextField).first, '99-99-99-001-000001');
    await tester.pumpAndSettle();
    expect(find.textContaining('99-99-99-001-000001 (TEST)'), findsWidgets);

    final farmerCount = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .where((p) => p.role == UserRole.farmer)
        .length;
    final farmCount = cache.readList('farms').length;

    // ── Technician dashboard totals ─────────────────────────────────────────
    await tester.pumpWidget(
        await signedInAs(DemoSeed.technicianId, const TechDashboardScreen()));
    await tester.pumpAndSettle();
    expect(metric('Registered farmers', '$farmerCount'), findsOneWidget);
    expect(metric('Farms on record', '$farmCount'), findsOneWidget);

    // ── MAO portal: same totals, same farmer ────────────────────────────────
    await tester.pumpWidget(
        await signedInAs(DemoSeed.maoId, const AdminOverviewScreen()));
    await tester.pumpAndSettle();
    expect(metric('Registered farmers', '$farmerCount'), findsOneWidget);
    expect(metric('Farms on record', '$farmCount'), findsOneWidget);

    await tester.pumpWidget(
        await signedInAs(DemoSeed.maoId, const AdminFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('admin-farmer-search')), '999999001000001');
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('admin-farmer-${ana.id}'));
    expect(row, findsOneWidget);
    expect(
        find.descendant(of: row, matching: find.text('Halimbawa, Ana S.')),
        findsOneWidget);
    expect(
      find.descendant(
          of: row,
          matching: find.textContaining('RSBSA 99-99-99-001-000001 (TEST)')),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: row,
          matching: find.textContaining(
              '1 farm • 0 active plantings • 0 harvest reports')),
      findsOneWidget,
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('99-99-99-001-000001 (synthetic test number)'),
        findsOneWidget);
    expect(find.textContaining('Rosario Beltran'), findsWidgets,
        reason: 'the technician who verified the account is named');
    expect(tester.takeException(), isNull);
  });
}

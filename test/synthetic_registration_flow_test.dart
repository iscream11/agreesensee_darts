import 'dart:convert';
import 'dart:io';

import 'package:agrisense/app.dart';
import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/core/utils/provisional_reference.dart';
import 'package:agrisense/core/utils/rsbsa.dart';
import 'package:agrisense/core/widgets/form_fields.dart';
import 'package:agrisense/core/widgets/metric_tile.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/dev/synthetic_rsbsa_registry.dart';
import 'package:agrisense/features/admin/admin_farmer_detail_screen.dart';
import 'package:agrisense/features/admin/admin_farmers_screen.dart';
import 'package:agrisense/features/admin/admin_overview_screen.dart';
import 'package:agrisense/features/auth/register_screen.dart';
import 'package:agrisense/features/farmer/profile_screen.dart';
import 'package:agrisense/features/technician/tech_dashboard_screen.dart';
import 'package:agrisense/features/technician/tech_farmers_screen.dart';
import 'package:agrisense/features/technician/tech_register_farmer_sheet.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/farm.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/models/rsbsa_record.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Registration on screen, in offline demo mode, with SYNTHETIC test numbers:
/// what the RSBSA lookup fills in on both registration forms, what it says when
/// a number is unknown or taken, and what a farmer without a number gets. The
/// MAO and Technician portals must then show the same farmer, because both read
/// the same records.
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

  /// A fresh app scope around [app], reading the shared store.
  ///
  /// The scope is not disposed when a test moves on to another sign-in.
  /// Riverpod 2.6.1 throws "Future already completed" when it disposes a
  /// provider that was dropped while still loading. The app never disposes its
  /// scope, so doing it here would test something that does not happen.
  Widget scoped(Widget app) => UncontrolledProviderScope(
        key: UniqueKey(),
        container: ProviderContainer(overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          agronomyDatasetProvider.overrideWithValue(agronomy),
          marketDatasetProvider.overrideWithValue(market),
        ]),
        child: app,
      );

  Widget page(Widget child) =>
      MaterialApp(theme: AppTheme.light(), home: child);

  /// [child] with [profileId] signed in.
  Future<Widget> signedInAs(String profileId, Widget child) async {
    await cache.writeObject('session_profile_id', {'id': profileId});
    return scoped(page(child));
  }

  /// A phone 450 dp wide, and long enough that nothing has to be scrolled to.
  void tallPhone(WidgetTester tester, {double width = 450}) {
    tester.view.physicalSize = Size(width * 2, 8000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  String fieldText(WidgetTester tester, String key) => tester
      .widget<EditableText>(find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      ))
      .controller
      .text;

  /// What a barangay dropdown holds, having checked that it shows the same. Its
  /// key changes when a lookup fills it in, so it is found by the start of it.
  String? dropdownValue(WidgetTester tester, String keyPrefix) {
    final field = find.byWidgetPredicate((w) {
      final key = w.key;
      return w is AppDropdown<String> &&
          key is ValueKey<String> &&
          key.value.startsWith(keyPrefix);
    });
    final held = tester.widget<AppDropdown<String>>(field).value;
    final shown = tester
        .state<FormFieldState<String>>(find.descendant(
            of: field, matching: find.byType(DropdownButtonFormField<String>)))
        .value;
    expect(shown, held, reason: '$keyPrefix shows what will be saved');
    return held;
  }

  Finder metric(String label, String value) => find.descendant(
        of: find.widgetWithText(MetricTile, label),
        matching: find.text(value),
      );

  // ── What a form must hold after a record is used ──────────────────────────

  /// Only a barangay on the municipality's list can be selected; record 4
  /// writes one the way an export might.
  String? selectable(String? onRecord) => onRecord == 'Brgy. Zone I'
      ? 'Zone I (Poblacion)'
      : AppConstants.barangays.contains(onRecord)
          ? onRecord
          : null;

  String areaText(double? ha) =>
      ha == null ? '' : '$ha'.replaceFirst(RegExp(r'\.0$'), '');

  /// The number typed three ways: as printed, with spaces, digits only.
  String typed(RsbsaRecord r, int i) => switch (i % 3) {
        0 => r.rsbsaNumber,
        1 => r.rsbsaNumber.replaceAll('-', ' '),
        _ => Rsbsa.normalize(r.rsbsaNumber),
      };

  final registrable = SyntheticRsbsaRegistry.records
      .where((r) =>
          r.rsbsaNumber.startsWith(SyntheticRsbsaRegistry.registrablePrefix))
      .toList();

  group('technician form', () {
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
          await signedInAs(DemoSeed.technicianId, const TechFarmersScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Register Farmer'));
      await tester.pumpAndSettle();
    }

    Future<void> search(WidgetTester tester, String number) async {
      await tester.enterText(
          find.byKey(const ValueKey('tech-rsbsa-field')), number);
      await tester.tap(find.byKey(const ValueKey('tech-rsbsa-search')));
      await tester.pumpAndSettle();
    }

    void expectDetails(WidgetTester tester, RsbsaRecord? r) {
      final at = r?.rsbsaNumber ?? 'no record';
      expect(fieldText(tester, 'tech-first-name'), r?.firstName ?? '',
          reason: at);
      expect(fieldText(tester, 'tech-middle-name'), r?.middleName ?? '',
          reason: at);
      expect(fieldText(tester, 'tech-last-name'),
          r?.lastNameWithExtension ?? '',
          reason: at);
      expect(fieldText(tester, 'tech-contact'), r?.contactNumber ?? '',
          reason: at);
      expect(fieldText(tester, 'tech-farm-area'), areaText(r?.farmAreaHa),
          reason: at);
      expect(dropdownValue(tester, 'tech-barangay-'), selectable(r?.barangay),
          reason: at);
      expect(dropdownValue(tester, 'tech-farm-barangay-'),
          selectable(r?.farmBarangay),
          reason: at);
      // The sign-in handle comes from the name; a password is never made up.
      expect(fieldText(tester, 'tech-email').isEmpty, r == null, reason: at);
      expect(fieldText(tester, 'tech-password'), isEmpty, reason: at);
    }

    testWidgets('each record fills the fields it has and leaves the rest empty',
        (tester) async {
      tallPhone(tester);
      await open(tester);
      expectDetails(tester, null);
      for (final (i, r) in registrable.indexed) {
        await search(tester, typed(r, i));
        expect(fieldText(tester, 'tech-rsbsa-field'), r.rsbsaNumber);
        expect(find.text(Rsbsa.syntheticLabel), findsOneWidget,
            reason: r.rsbsaNumber);
        expect(find.textContaining('Found in RSBSA registry'), findsNothing);
        expectDetails(tester, r);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unknown number and a number in use are reported',
        (tester) async {
      tallPhone(tester);
      await open(tester);

      await search(tester, SyntheticRsbsaRegistry.notFoundNumber);
      expect(
          find.text('No RSBSA record found for '
              '${SyntheticRsbsaRegistry.notFoundNumber}'),
          findsOneWidget);
      expectDetails(tester, null);

      // Juan's number. The registry row with it is someone else's (fictional)
      // record and must not appear.
      await search(tester, '999999002000123');
      expect(find.text('Already registered: Juan Dela Cruz'), findsOneWidget);
      expect(find.text('Already registered — open the farmer instead'),
          findsOneWidget);
      expect(find.textContaining('Luzviminda'), findsNothing);
      expectDetails(tester, null);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        "changing the number takes back the record's details, but not what the "
        'technician typed', (tester) async {
      tallPhone(tester);
      await open(tester);
      await tester.enterText(
          find.byKey(const ValueKey('tech-contact')), '0900 000 7777');
      await search(tester, registrable.first.rsbsaNumber);
      expectDetails(tester, registrable.first);
      await tester.enterText(
          find.byKey(const ValueKey('tech-last-name')), 'Halimbawa Iba');
      expect(fieldText(tester, 'tech-email'), 'ana.halimbawaiba@agrisense.ph');
      await tester.enterText(
          find.byKey(const ValueKey('tech-rsbsa-field')), '');
      await tester.pumpAndSettle();

      expect(fieldText(tester, 'tech-email'), isEmpty,
          reason: "it was built from the record's first name");
      expect(fieldText(tester, 'tech-first-name'), isEmpty);
      expect(fieldText(tester, 'tech-middle-name'), isEmpty);
      expect(fieldText(tester, 'tech-farm-area'), isEmpty);
      expect(dropdownValue(tester, 'tech-barangay-'), isNull);
      expect(dropdownValue(tester, 'tech-farm-barangay-'), isNull);
      expect(fieldText(tester, 'tech-last-name'), 'Halimbawa Iba');
      expect(fieldText(tester, 'tech-contact'), '0900 000 7777');
      expect(find.text(Rsbsa.syntheticLabel), findsNothing);
      expect(
          find.textContaining('Will be saved as Unverified — no RSBSA number. '
              'A provisional reference (PROV- and six digits) will be issued'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('registration form', () {
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(scoped(page(const RegisterScreen())));
      await tester.pumpAndSettle();
    }

    Future<void> search(WidgetTester tester, String number) async {
      await tester.enterText(
          find.byKey(const ValueKey('reg-rsbsa-field')), number);
      await tester.tap(find.byKey(const ValueKey('reg-rsbsa-search')));
      await tester.pumpAndSettle();
    }

    void expectDetails(WidgetTester tester, RsbsaRecord? r) {
      final at = r?.rsbsaNumber ?? 'no record';
      expect(fieldText(tester, 'reg-first-name'), r?.firstName ?? '',
          reason: at);
      expect(fieldText(tester, 'reg-middle-name'), r?.middleName ?? '',
          reason: at);
      expect(fieldText(tester, 'reg-last-name'), r?.lastNameWithExtension ?? '',
          reason: at);
      expect(fieldText(tester, 'reg-contact'), r?.contactNumber ?? '',
          reason: at);
      expect(fieldText(tester, 'reg-farm-area'), areaText(r?.farmAreaHa),
          reason: at);
      expect(dropdownValue(tester, 'reg-barangay-'), selectable(r?.barangay),
          reason: at);
      // Asked for only once there is a farm area.
      if (r?.farmAreaHa != null) {
        expect(dropdownValue(tester, 'reg-farm-barangay-'),
            selectable(r?.farmBarangay),
            reason: at);
      }
      // Never on a record, so never filled in.
      for (final key in [
        'reg-username',
        'reg-email',
        'reg-password',
        'reg-confirm-password',
      ]) {
        expect(fieldText(tester, key), isEmpty, reason: '$at $key');
      }
    }

    testWidgets('each record fills the fields it has and leaves the rest empty',
        (tester) async {
      tallPhone(tester);
      await open(tester);
      expectDetails(tester, null);
      for (final (i, r) in registrable.indexed) {
        await search(tester, typed(r, i));
        expect(fieldText(tester, 'reg-rsbsa-field'), r.rsbsaNumber);
        expect(find.textContaining(Rsbsa.syntheticLabel), findsOneWidget,
            reason: r.rsbsaNumber);
        expect(find.textContaining('MAO RSBSA registry'), findsNothing);
        // Nothing is copied until the farmer says the record is theirs.
        expectDetails(tester, null);
        await tester.tap(find.text('Use these details'));
        await tester.pumpAndSettle();
        expect(find.textContaining(Rsbsa.syntheticLabel), findsOneWidget,
            reason: r.rsbsaNumber);
        expectDetails(tester, r);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unknown number and a number in use are reported',
        (tester) async {
      tallPhone(tester);
      await open(tester);

      await search(tester, SyntheticRsbsaRegistry.notFoundNumber);
      expect(
          find.text('No RSBSA record found for '
              '${SyntheticRsbsaRegistry.notFoundNumber}'),
          findsOneWidget);
      expectDetails(tester, null);

      for (final r in SyntheticRsbsaRegistry.records
          .where((r) => !registrable.contains(r))) {
        await search(tester, r.rsbsaNumber);
        expect(find.text('This RSBSA number is already registered'),
            findsOneWidget);
        expect(find.text('This RSBSA number already has an account'),
            findsOneWidget);
        // Whoever is asking may not be that farmer: no details of the account
        // or of the registry row.
        expect(find.text('Use these details'), findsNothing);
        expect(find.textContaining(r.firstName), findsNothing);
        expect(find.textContaining('Juan'), findsNothing);
        expectDetails(tester, null);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('searching without a number says what to do instead',
        (tester) async {
      tallPhone(tester);
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('reg-rsbsa-search')));
      await tester.pumpAndSettle();
      expect(find.textContaining('If you do not have one, leave it blank'),
          findsOneWidget);
      expect(find.text('RSBSA number is required'), findsNothing);
    });

    testWidgets("clearing the number takes back the record's details",
        (tester) async {
      tallPhone(tester);
      await open(tester);
      await search(tester, registrable.first.rsbsaNumber);
      await tester.tap(find.text('Use these details'));
      await tester.pumpAndSettle();
      expectDetails(tester, registrable.first);
      expect(find.textContaining('will confirm this number'), findsOneWidget);

      await tester.enterText(
          find.byKey(const ValueKey('reg-rsbsa-field')), '');
      await tester.pumpAndSettle();
      expectDetails(tester, null);
      expect(find.textContaining('your account stays unverified'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a 320 dp wide phone', (tester) async {
      tallPhone(tester, width: 320);
      await open(tester);
      expect(tester.takeException(), isNull);
      await search(tester, registrable.first.rsbsaNumber);
      await tester.tap(find.text('Use these details'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('typing a number drops down the test numbers that match',
      (tester) async {
    tallPhone(tester, width: 320);
    Finder row(String n) => find.byKey(ValueKey('rsbsa-suggestion-$n'));

    Future<void> check(String prefix) async {
      final field = find.byKey(ValueKey('$prefix-rsbsa-field'));
      Future<void> type(String text) async {
        await tester.enterText(field, text);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining('${Rsbsa.syntheticLabel} ('), findsNothing);
      await type('99');
      // The three numbers that seeded accounts hold are not offered.
      expect(find.text('${Rsbsa.syntheticLabel} (46)'), findsOneWidget);
      await type('99-99-99-001-00004');
      expect(find.text('${Rsbsa.syntheticLabel} (7)'), findsOneWidget);
      expect(row('99-99-99-001-000039'), findsNothing);
      await type('12');
      expect(find.textContaining('${Rsbsa.syntheticLabel} ('), findsNothing);

      await type('99999900100004');
      await tester.tap(row('99-99-99-001-000040'));
      await tester.pumpAndSettle();
      expect(fieldText(tester, '$prefix-rsbsa-field'), '99-99-99-001-000040');
      expect(row('99-99-99-001-000040'), findsNothing);
      expect(find.textContaining(Rsbsa.syntheticLabel), findsOneWidget,
          reason: 'picking a number searches for it');
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(scoped(page(const RegisterScreen())));
    await tester.pumpAndSettle();
    await check('reg');

    await tester.pumpWidget(
        await signedInAs(DemoSeed.technicianId, const TechFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register Farmer'));
    await tester.pumpAndSettle();
    await check('tech');
    expect(fieldText(tester, 'tech-first-name'), 'Salvador');
  });

  testWidgets('the Account tab fits a 320 dp wide phone', (tester) async {
    tallPhone(tester, width: 320);
    final withoutNumber = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .firstWhere((p) => p.provisionalReference != null);
    for (final id in [withoutNumber.id, DemoSeed.juanId]) {
      await tester
          .pumpWidget(await signedInAs(id, const FarmerProfileScreen()));
      await tester.pumpAndSettle();
      expect(find.text('RSBSA registration'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'a farmer without an RSBSA number registers, gets a provisional '
      'reference and stays unverified; every portal labels it', (tester) async {
    tallPhone(tester);

    // ── The farmer registers, in the real app ───────────────────────────────
    await tester.pumpWidget(scoped(const AgriSenseApp()));
    await tester.pumpAndSettle();
    // The sign-in screen is not what is being tested. In the wide test font its
    // demo accounts card reports layout errors; those are dropped here, and any
    // error after this point fails the test.
    tester.takeException();
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();

    Future<void> type(String key, String text) =>
        tester.enterText(find.byKey(ValueKey(key)), text);
    await type('reg-first-name', 'Walang');
    await type('reg-last-name', 'Numero');
    await type('reg-username', 'walang.numero');
    await type('reg-email', 'walang@test.local');
    await type('reg-contact', '0900 000 7001');
    await type('reg-password', 'secret123');
    await type('reg-confirm-password', 'secret123');
    await tester.tap(find.byKey(const ValueKey('reg-barangay-null')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adgao').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reg-submit')));
    await tester.pumpAndSettle();
    expect(
        find.text('None. You will get a provisional reference, which is not an '
            'RSBSA number.'),
        findsOneWidget);
    await tester.tap(find.text('Confirm & create account'));
    await tester.pumpAndSettle();

    // Told on the next screen, after the router has left the form.
    const labelled = 'Provisional reference — not an RSBSA number: PROV-000005';
    expect(find.byType(RegisterScreen), findsNothing);
    expect(find.textContaining('Account created. $labelled'), findsOneWidget);

    // ── What was stored ─────────────────────────────────────────────────────
    final saved = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .singleWhere((p) => p.email == 'walang@test.local');
    expect(saved.rsbsaNumber, isNull);
    expect(saved.provisionalReference, 'PROV-000005');
    expect(saved.verification, AccountVerification.unverified);

    // ── The farmer's Account tab ────────────────────────────────────────────
    await tester.pumpWidget(
        await signedInAs(saved.id, const FarmerProfileScreen()));
    await tester.pumpAndSettle();
    expect(find.text(ProvisionalReference.label), findsOneWidget);
    expect(find.text('PROV-000005'), findsOneWidget);
    expect(find.text('Not recorded'), findsOneWidget,
        reason: 'no RSBSA number is shown in its place');
    expect(find.text('Unverified'), findsOneWidget);

    // ── Technician roster ───────────────────────────────────────────────────
    await tester.pumpWidget(
        await signedInAs(DemoSeed.technicianId, const TechFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'prov-000005');
    await tester.pumpAndSettle();
    expect(find.text('Walang Numero'), findsOneWidget);
    expect(find.text('Brgy. Adgao • $labelled'), findsOneWidget);
    expect(find.textContaining('RSBSA 99-99-99'), findsNothing,
        reason: 'its digits are not searched for in RSBSA numbers');

    // ── MAO registry and farmer record ──────────────────────────────────────
    await tester.pumpWidget(
        await signedInAs(DemoSeed.maoId, const AdminFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('admin-farmer-search')), 'PROV-000005');
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('admin-farmer-${saved.id}'));
    expect(row, findsOneWidget);
    expect(find.textContaining('Showing 1 of '), findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining(labelled)),
        findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(AdminFarmerDetailScreen), findsOneWidget);
    expect(find.text(ProvisionalReference.label), findsOneWidget);
    expect(find.text('PROV-000005'), findsOneWidget);
    expect(find.textContaining('provisional reference cannot be verified'),
        findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.ancestor(
                of: find.text('Verify'), matching: find.byType(FilledButton)))
            .onPressed,
        isNull,
        reason: 'there is no RSBSA number to verify');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a technician registers a farmer without an RSBSA number',
      (tester) async {
    tallPhone(tester);
    await tester.pumpWidget(
        await signedInAs(DemoSeed.technicianId, const TechFarmersScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register Farmer'));
    await tester.pumpAndSettle();

    Future<void> type(String key, String text) =>
        tester.enterText(find.byKey(ValueKey(key)), text);
    Future<void> pick(String key, String barangay) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(barangay).last);
      await tester.pumpAndSettle();
    }

    await type('tech-first-name', 'Wala');
    await type('tech-last-name', 'Pang');
    await type('tech-password', 'secret123');
    await type('tech-farm-area', '0.6');
    await pick('tech-barangay-0', 'Adgao');
    await pick('tech-farm-barangay-0', 'Ago');
    await tester.tap(find.byKey(const ValueKey('tech-register-submit')));
    await tester.pumpAndSettle();

    expect(find.byType(RegisterFarmerInterviewSheet), findsNothing);
    expect(
        find.text('Registered Wala Pang — Unverified. Provisional reference — '
            'not an RSBSA number: PROV-000005.'),
        findsOneWidget);
    final saved = cache
        .readList('profiles')
        .map(Profile.fromMap)
        .singleWhere((p) => p.fullName == 'Wala Pang');
    expect(saved.provisionalReference, 'PROV-000005');
    expect(saved.verification, AccountVerification.unverified);
    expect(saved.verifiedBy, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'synthetic RSBSA lookup fills the technician form; the registered farmer '
      'and totals match in the Technician and MAO portals', (tester) async {
    tallPhone(tester);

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
    expect(ana.provisionalReference, isNull);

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
